import AppKit
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Observation
import SwiftUI

/// The state of the booth: what mode it is in, what the shutter is doing, and which shot is being looked at.
@MainActor
@Observable
final class AppModel {
    /// In the order of the mode switch, which is also the order of the keys 1, 2 and 3.
    enum Mode: String, CaseIterable, Identifiable {
        case photo
        case video
        case strip

        var id: String { rawValue }

        /// The key that picks this mode: 1, 2 or 3 by its place in the mode switch.
        var key: Character {
            Character("\((Mode.allCases.firstIndex(of: self) ?? 0) + 1)")
        }

        var title: String {
            switch self {
            case .photo: "Photo"
            case .strip: "Strip"
            case .video: "Video"
            }
        }

        var symbol: String {
            switch self {
            case .photo: "camera.fill"
            case .strip: "square.grid.2x2.fill"
            case .video: "video.fill"
            }
        }
    }

    enum Phase: Equatable {
        case idle
        /// Counting down, with this many seconds left.
        case countdown(Int)
        case capturing
        case recording
        /// Writing the strip or the movie.
        case finishing
    }

    enum Shelf {
        case filmstrip
        case effects
    }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let symbol: String
    }

    static let timerChoices = [0, 3, 5, 10]
    static let gridRowHeights: ClosedRange<CGFloat> = 90...340
    static let shotsPerStrip = 4

    let camera: CameraModel
    let library: Library
    /// Tips on the light, the angle and the framing, and pose ideas (see `PhotoCoach`).
    let coach: CoachModel
    let sounds = SoundPlayer()
    let isDemo: Bool

    var mode: Mode {
        didSet {
            guard mode != oldValue else { return }
            defaults.set(mode.rawValue, forKey: Keys.mode)
            modeChanged()
        }
    }

    var timerSeconds: Int {
        didSet { defaults.set(timerSeconds, forKey: Keys.timer) }
    }

    var flashEnabled: Bool {
        didSet { defaults.set(flashEnabled, forKey: Keys.flash) }
    }

    var highResolutionStills: Bool {
        didSet {
            defaults.set(highResolutionStills, forKey: Keys.highResolution)
            camera.wantsFullSizeStills = highResolutionStills
        }
    }

    /// Whether the label with the live picture's size and the next shot's size is shown on the stage.
    var showsSizes: Bool {
        didSet { defaults.set(showsSizes, forKey: Keys.showsSizes) }
    }

    /// What each camera's full-size photos turned out to be, by camera and lens: the size of the lens's whole
    /// picture as a photo, "1234x567", or "none" if the photo did not show the preview's picture.
    private var fullSizeResults: [String: String] {
        didSet { defaults.set(fullSizeResults, forKey: Keys.fullSizeResults) }
    }

    /// How many photos one press takes in Photo mode. More than one is a burst (see `Burst`).
    var burstCount: Int {
        didSet { defaults.set(burstCount, forKey: Keys.burst) }
    }

    /// True when the next press of the shutter takes a burst.
    var takesBurst: Bool { mode == .photo && Burst.isOn(burstCount) }

    var stripLayout: StripLayout {
        didSet { defaults.set(stripLayout.rawValue, forKey: Keys.stripLayout) }
    }

    var soundsEnabled: Bool {
        didSet {
            defaults.set(soundsEnabled, forKey: Keys.sounds)
            sounds.isEnabled = soundsEnabled
        }
    }

    var shelf: Shelf = .filmstrip {
        didSet { if shelf != oldValue { restartEffectPreviews() } }
    }

    /// The shot shown in place of the live preview, if any.
    var selectedID: LibraryItem.ID?

    /// Whether the grid of all shots has taken the place of the camera. It stays true while a shot opened
    /// from the grid is being looked at, so that Escape goes back to the grid and not to the camera.
    private(set) var showsGrid = false
    /// Goes up by one each time the grid is opened. Each opening is a new grid, so that it starts at the bottom
    /// even when it is opened again while the last one is still fading out.
    private(set) var gridOpenings = 0

    /// The shot marked with a ring in the grid: the one the arrow keys have reached, or the one last looked at.
    private(set) var gridCursorID: LibraryItem.ID?

    /// Whether the grid shows only the shots marked as favorites. It stays as it was left while Booth runs, as a
    /// filter does in Photos, and starts off at each launch, so a forgotten filter never hides shots.
    private(set) var gridShowsFavoritesOnly = false

    /// How tall a row of the grid aims to be, in points. The size slider and a pinch change it.
    var gridRowHeight: CGFloat {
        didSet { defaults.set(Double(gridRowHeight), forKey: Keys.gridRowHeight) }
    }

    /// The dates of the shots on screen in the grid, shown as the window's title while the grid is open.
    var gridTitle = ""

    /// The grid's rows as it last laid them out, so the up and down arrows know what is above and below a shot.
    @ObservationIgnored var gridRows: [ShotGridLayout.Row] = []

    /// The zoom the picture is heading for. The picture follows over a moment, so a step is a glide and not a jump.
    private(set) var zoomTarget: CGFloat = 1
    private var zoomTask: Task<Void, Never>?

    private(set) var phase: Phase = .idle
    private(set) var stripShotsTaken = 0
    /// How many photos of the burst under way have been taken.
    private(set) var burstShotsTaken = 0
    private(set) var recordingStarted: Date?
    private(set) var stageFlash = false
    private(set) var toast: Toast?
    private(set) var effectPreviews: [Effect: CGImage] = [:]

    private let defaults: UserDefaults
    private let flash = ScreenFlash()
    private var captureTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var warnedAboutMicrophone = false

    private enum Keys {
        static let mode = "captureMode"
        static let timer = "timerSeconds"
        static let flash = "screenFlash"
        static let highResolution = "highResolutionStills"
        static let burst = "burstCount"
        static let stripLayout = "stripLayout"
        static let sounds = "sounds"
        static let gridRowHeight = "gridRowHeight"
        static let showsSizes = "showsSizes"
        static let fullSizeResults = "fullSizePhotos"
    }

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        let isDemo = arguments.contains("--demo")
        self.isDemo = isDemo
        let defaults = isDemo ? (UserDefaults(suiteName: "com.pats.booth.demo") ?? .standard) : UserDefaults.standard
        self.defaults = defaults

        camera = CameraModel(defaults: defaults, isDemo: isDemo)
        coach = CoachModel(defaults: defaults, hub: camera.engine.hub, context: camera.engine.ciContext)
        if isDemo {
            let folder = ProcessInfo.processInfo.environment["BOOTH_DEMO_FOLDER"].map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("Booth Demo", isDirectory: true)
            library = Library(defaults: defaults, folder: folder, photosAvailable: false, keepsFileFavorites: true)
        } else {
            library = Library(defaults: defaults)
        }

        mode = Mode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .photo
        timerSeconds = defaults.object(forKey: Keys.timer) as? Int ?? 3
        flashEnabled = defaults.object(forKey: Keys.flash) as? Bool ?? true
        highResolutionStills = defaults.object(forKey: Keys.highResolution) as? Bool ?? true
        showsSizes = defaults.object(forKey: Keys.showsSizes) as? Bool ?? true
        fullSizeResults = defaults.dictionary(forKey: Keys.fullSizeResults) as? [String: String] ?? [:]
        burstCount = Burst.count(fromStored: defaults.object(forKey: Keys.burst) as? Int)
        stripLayout = StripLayout(rawValue: defaults.string(forKey: Keys.stripLayout) ?? "") ?? .strip
        soundsEnabled = defaults.object(forKey: Keys.sounds) as? Bool ?? true
        let rowHeight = CGFloat(defaults.object(forKey: Keys.gridRowHeight) as? Double ?? 150)
        gridRowHeight = min(max(rowHeight, Self.gridRowHeights.lowerBound), Self.gridRowHeights.upperBound)
        sounds.isEnabled = soundsEnabled
        camera.wantsFullSizeStills = highResolutionStills
        camera.isVideoMode = mode == .video
        zoomTarget = camera.zoom
        // The camera's own zoom can be set outside Booth. The buttons follow it.
        camera.onZoomAdopted = { [weak self] zoom in
            guard let self, self.zoomTarget != zoom else { return }
            self.zoomTask?.cancel()
            self.zoomTarget = zoom
        }
        // The coach looks at the live picture, and during a countdown, so there is time to act on a tip.
        // Not while a shot is being taken: the flash would throw off the light it reads.
        coach.canLook = { [weak self] in
            guard let self, self.isLive, self.camera.hasFrames else { return false }
            switch self.phase {
            case .idle, .countdown: return true
            default: return false
            }
        }
    }

    // MARK: Lifecycle

    func start() async {
        await library.refreshStorage()
        if mode == .video { await prepareMicrophone() }
        await camera.start()
    }

    /// The app came forward again. The user may have changed a permission in System Settings meanwhile.
    func becameActive() async {
        await camera.retryIfNeeded()
        await library.refreshStorage()
    }

    func shutDown() {
        captureTask?.cancel()
        previewTask?.cancel()
        camera.stop()
    }

    // MARK: Viewing

    var selectedItem: LibraryItem? {
        guard let selectedID else { return nil }
        return library.items.first { $0.id == selectedID }
    }

    var isViewing: Bool { selectedItem != nil }

    /// The grid is on screen: it is open, and no shot is open over it.
    var isBrowsing: Bool { showsGrid && !isViewing }

    /// The camera's picture is on screen, and not a shot or the grid.
    var isLive: Bool { !showsGrid && !isViewing }

    /// The shot ringed in the grid, if it is in the grid. One taken out of Favorites while only favorites show
    /// is not.
    var gridCursorItem: LibraryItem? {
        guard let gridCursorID else { return nil }
        return gridItems.first { $0.id == gridCursorID }
    }

    /// The shots in the order the grid shows them: oldest first, so the newest is at the bottom, as in Photos.
    /// The filmstrip runs the other way, newest first. With only favorites shown, the others are left out.
    var gridItems: [LibraryItem] {
        let all = library.items.reversed()
        return gridShowsFavoritesOnly ? all.filter(\.isFavorite) : Array(all)
    }

    /// The shots the arrow keys step through while a shot is open: every shot, or with a shot opened from the
    /// grid of favorites, the favorites. The open shot stays in the list after it is taken out of Favorites, so
    /// the arrows still go on from it.
    private var steppingItems: [LibraryItem] {
        guard showsGrid, gridShowsFavoritesOnly else { return library.items }
        return library.items.filter { $0.isFavorite || $0.id == selectedID }
    }

    /// The shot that Favorite, Copy, Show and Delete act on: the one being looked at, or the one marked in the grid.
    var targetItem: LibraryItem? {
        selectedItem ?? (isBrowsing ? gridCursorItem : nil)
    }

    var isBusy: Bool { phase != .idle }

    /// Picks the shape shots are cut to. Not while a countdown, a strip or a recording is under way: the four
    /// shots of a strip must match, and a video keeps the shape it started with.
    func setShotRatio(_ ratio: ShotRatio) {
        guard !isBusy else { return }
        camera.shotRatio = ratio
    }

    func select(_ item: LibraryItem?) {
        guard !isBusy else { return }
        withAnimation(.smooth(duration: 0.3)) { selectedID = item?.id }
    }

    /// The player of the video being looked at, if there is one. The viewer sets it so Space can play and pause.
    @ObservationIgnored weak var viewerPlayer: AVPlayer?

    /// Space is a second shutter key: it takes the photo, starts the strip, starts and stops a recording.
    /// While a video is being looked at, it plays and pauses that video instead, as Space does everywhere on a Mac.
    /// In the grid it opens the marked shot, as it does in Photos.
    func space() {
        if isBrowsing, let item = gridCursorItem {
            open(item)
        } else if selectedItem?.kind == .video, let player = viewerPlayer {
            if player.timeControlStatus == .paused {
                if let end = player.currentItem?.duration, end.isNumeric, player.currentTime() >= end {
                    player.seek(to: .zero)
                }
                player.play()
            } else {
                player.pause()
            }
        } else {
            shutter()
        }
    }

    /// Picks the shooting mode and returns to the camera if a shot was being looked at.
    /// Does nothing in the middle of a countdown, a capture or a recording. Says whether it switched.
    @discardableResult
    func switchMode(to mode: Mode) -> Bool {
        guard !isBusy else { return false }
        if !isLive { backToCamera() }
        withAnimation(.snappy(duration: 0.3)) { self.mode = mode }
        return true
    }

    /// Leaves the shot being looked at, and the grid, for the live camera.
    func backToCamera() {
        withAnimation(.smooth(duration: 0.3)) {
            selectedID = nil
            showsGrid = false
        }
        gridCursorID = nil
    }

    /// Stops looking at a shot. A shot opened from the grid goes back to the grid, where it is left marked.
    /// Any other goes back to the camera.
    func closeViewer() {
        if showsGrid, let selectedID { gridCursorID = selectedID }
        withAnimation(.smooth(duration: 0.3)) { selectedID = nil }
    }

    /// Moves through the shots, as the left and right arrows do. From the live preview, stepping forward opens
    /// the newest shot. In the grid, it moves the ring left or right, and there right is toward the newest.
    func step(_ offset: Int) {
        guard !isBusy, !library.items.isEmpty else { return }
        if isBrowsing {
            moveGridCursor(by: offset)
            return
        }
        let items = steppingItems
        guard let current = selectedItem, let index = items.firstIndex(of: current) else {
            if offset > 0 { select(items.first) }
            return
        }
        let next = index + offset
        if next < 0 {
            // Before the newest shot comes the camera. A shot opened from the grid stays where it is.
            if !showsGrid { backToCamera() }
        } else if next < items.count {
            select(items[next])
        }
    }

    // MARK: The grid of all shots

    /// Opens the grid of all shots, or leaves it. Says whether it did anything.
    @discardableResult
    func toggleGrid() -> Bool {
        guard !isBusy else { return false }
        if isBrowsing {
            backToCamera()
        } else if isViewing, showsGrid {
            closeViewer()
        } else {
            // The grid always opens at the bottom, on the newest shots, with no shot marked. That holds when it
            // is opened from a shot too: the shot being looked at does not decide where the grid starts.
            gridCursorID = nil
            gridOpenings += 1
            withAnimation(.smooth(duration: 0.3)) {
                showsGrid = true
                selectedID = nil
            }
        }
        return true
    }

    /// Shows only the favorites in the grid, or every shot again. From the camera or a shot, it opens the grid
    /// showing only favorites. Says whether it did anything.
    @discardableResult
    func toggleFavoritesOnly() -> Bool {
        guard !isBusy, library.supportsFavorites else { return false }
        guard showsGrid else {
            gridShowsFavoritesOnly = true
            return toggleGrid()
        }
        withAnimation(.smooth(duration: 0.3)) {
            gridShowsFavoritesOnly.toggle()
            // A new grid, which starts at the bottom like any opening. The ring stays if its shot is still shown.
            if !gridItems.contains(where: { $0.id == gridCursorID }) { gridCursorID = nil }
            gridOpenings += 1
        }
        return true
    }

    /// Opens a shot from the grid.
    func open(_ item: LibraryItem) {
        guard !isBusy else { return }
        gridCursorID = item.id
        withAnimation(.smooth(duration: 0.3)) { selectedID = item.id }
    }

    /// Moves the grid's ring to the shot before or after, in the grid's order. With no ring yet, it starts on
    /// the newest shot, the last one in the grid.
    func moveGridCursor(by offset: Int) {
        let items = gridItems
        guard isBrowsing, !items.isEmpty else { return }
        guard let index = items.firstIndex(where: { $0.id == gridCursorID }) else {
            gridCursorID = items[items.count - 1].id
            return
        }
        gridCursorID = items[min(max(index + offset, 0), items.count - 1)].id
    }

    /// Moves the grid's ring to the shot above or below. With no ring yet, it starts on the newest shot.
    func moveGridCursor(rows offset: Int) {
        let items = gridItems
        guard isBrowsing, !items.isEmpty else { return }
        guard let index = items.firstIndex(where: { $0.id == gridCursorID }) else {
            gridCursorID = items[items.count - 1].id
            return
        }
        let next = ShotGridLayout.index(from: index, movingRows: offset, in: gridRows, spacing: Metrics.gridSpacing)
        if let next, items.indices.contains(next) { gridCursorID = items[next].id }
    }

    /// Makes the shots in the grid larger or smaller by a factor.
    func zoomGrid(by factor: CGFloat) {
        let heights = Self.gridRowHeights
        gridRowHeight = min(max(gridRowHeight * factor, heights.lowerBound), heights.upperBound)
    }

    func toggleFavorite(_ item: LibraryItem) {
        // In the grid of favorites, a shot taken out leaves the grid, and the ring goes to its neighbor.
        let shown = gridItems
        let index = shown.firstIndex(of: item)
        Task {
            switch await library.toggleFavorite(item) {
            case true?: show("Added to Favorites", symbol: "heart.fill")
            case false?:
                if gridShowsFavoritesOnly, gridCursorID == item.id, !isViewing, let index {
                    let neighbor = shown.indices.contains(index + 1) ? shown[index + 1] : (index > 0 ? shown[index - 1] : nil)
                    gridCursorID = neighbor?.id
                }
                show("Removed from Favorites", symbol: "heart.slash.fill")
            case nil: show("Couldn't change that shot.", symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    /// The F key: favorites the shot being looked at (or marked in the grid), or takes it out of Favorites.
    /// Says whether there was a shot to act on, so the key goes on to the system when there was not.
    @discardableResult
    func favoriteKey() -> Bool {
        guard let item = targetItem else { return false }
        if library.canFavorite(item) {
            toggleFavorite(item)
        } else {
            // Favorites are a Photos feature. A file in Pictures › Booth has nowhere to keep the mark.
            show("Favorites need your shots kept in Photos.", symbol: "heart.slash")
        }
        return true
    }

    func delete(_ item: LibraryItem) {
        let items = library.items
        let index = items.firstIndex(of: item)
        Task {
            guard await library.delete(item) else { return }
            // Step to the neighbor, so deleting several in a row is one key press each.
            let neighbor = index.flatMap { i in items.indices.contains(i + 1) ? items[i + 1] : (i > 0 ? items[i - 1] : nil) }
            if gridCursorID == item.id { gridCursorID = neighbor?.id }
            guard selectedID == item.id else { return }
            withAnimation(.smooth(duration: 0.3)) { selectedID = neighbor?.id }
        }
    }

    func reveal(_ item: LibraryItem) {
        switch item.source {
        case .photos(let identifier):
            PhotosBridge.reveal(assetIdentifier: identifier)
        case .file(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func copy(_ item: LibraryItem) {
        Task {
            guard let url = try? await library.exportURL(for: item) else {
                show("Couldn't copy that shot.", symbol: "exclamationmark.triangle.fill")
                return
            }
            // A photo is copied as its file and as a picture, so it pastes into apps that take either.
            // Making the picture form is kept off the main thread.
            let png = item.kind == .photo ? await Task.detached { ShotClipboard.pngData(ofImageAt: url) }.value : nil
            ShotClipboard.write(fileAt: url, png: png, to: .general)
            show("Copied", symbol: "doc.on.doc.fill")
        }
    }

    /// Lets go of the camera and takes it again. Not while a shot is being taken or a video is recording.
    func resetCamera() {
        guard !isBusy else { return }
        camera.resetCamera()
    }

    // MARK: Zoom

    /// Whether the zoom can be changed now: the live picture is on screen and frames are coming in.
    var canZoom: Bool { isLive && camera.hasFrames }

    /// Takes the live picture to `value`. Zoom may change at any time, during a countdown or a recording too,
    /// because it never changes the size of what is saved.
    func zoom(to value: CGFloat) {
        guard canZoom else { return }
        let scale = camera.zoomScale
        let target = ShotZoom.clamped(value, in: scale)
        zoomTarget = target
        zoomTask?.cancel()
        let start = camera.zoom
        guard start != target else { return }
        // A camera that zooms with its own lenses is told where to go once. Booth's own enlarging glides there.
        if camera.usesLensZoom {
            camera.zoom = target
            return
        }
        zoomTask = Task { [weak self] in
            let steps = 12
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(16))
                guard let self, !Task.isCancelled else { return }
                let progress = CGFloat(step) / CGFloat(steps)
                let eased = progress * progress * (3 - 2 * progress)
                // Zoom looks even when it grows by a ratio, not by an amount.
                self.camera.zoom = step == steps ? target : ShotZoom.clamped(start * pow(target / start, eased))
            }
        }
    }

    /// Sets the zoom at once, with no glide. A pinch uses this, because the fingers are the glide.
    func setZoom(_ value: CGFloat) {
        guard canZoom else { return }
        zoomTask?.cancel()
        let zoom = ShotZoom.clamped(value, in: camera.zoomScale)
        zoomTarget = zoom
        camera.zoom = zoom
    }

    /// One press of a zoom key: to the next step in (1) or out (-1). Says whether the key did anything here.
    @discardableResult
    func zoomStep(_ presses: Int) -> Bool {
        guard canZoom else { return false }
        zoom(to: ShotZoom.stepped(zoomTarget, by: presses, in: camera.zoomScale))
        return true
    }

    // MARK: Shutter

    /// The one big button. What it does depends on what is happening.
    func shutter() {
        if selectedID != nil || showsGrid {
            backToCamera()
            return
        }
        switch phase {
        case .idle:
            guard camera.hasFrames else { return }
            begin()
        case .countdown:
            cancelCapture()
        case .recording:
            stopRecording()
        case .capturing, .finishing:
            break
        }
    }

    func cancelCapture() {
        guard case .countdown = phase else { return }
        captureTask?.cancel()
    }

    /// Backs out of whatever is in the way: a countdown, a shot being looked at, the grid, the effects shelf.
    /// Says whether there was anything to back out of, so that Escape can go on to the system when there was not.
    @discardableResult
    func escape() -> Bool {
        if case .countdown = phase {
            cancelCapture()
        } else if selectedID != nil {
            closeViewer()
        } else if showsGrid {
            backToCamera()
        } else if shelf == .effects {
            withAnimation(.smooth(duration: 0.35)) { shelf = .filmstrip }
        } else {
            return false
        }
        return true
    }

    private func begin() {
        let mode = mode
        captureTask = Task { [weak self] in
            guard let self else { return }
            do {
                switch mode {
                case .photo: try await self.runPhoto()
                case .strip: try await self.runStrip()
                case .video: try await self.runVideo()
                }
            } catch is CancellationError {
                // The countdown was cancelled. Nothing was taken.
            } catch {
                self.show(error.localizedDescription, symbol: "exclamationmark.triangle.fill")
            }
            self.flash.release()
            self.stageFlash = false
            self.stripShotsTaken = 0
            self.burstShotsTaken = 0
            if mode == .strip { self.coach.hidePose() }
            if self.phase != .recording {
                withAnimation(.snappy) { self.phase = .idle }
            }
        }
    }

    private func countdown(_ seconds: Int) async throws {
        guard seconds > 0 else { return }
        for remaining in stride(from: seconds, to: 0, by: -1) {
            withAnimation(.snappy(duration: 0.25)) { phase = .countdown(remaining) }
            sounds.play(.tick)
            try await Task.sleep(for: .seconds(1))
        }
    }

    private func runPhoto() async throws {
        if Burst.isOn(burstCount) {
            try await runBurst(burstCount)
            return
        }
        try await countdown(timerSeconds)
        phase = .capturing
        let settings = pictureSettings.items
        let (image, fromCamera) = try await takeStill()
        let note = ShotNote(source: fromCamera ? .fullSize : .videoFrame, settings: settings)
        let context = camera.engine.ciContext
        let encoded = await Task.detached(priority: .userInitiated) {
            StillProcessor.encode(image, context: context, note: note)
        }.value
        guard let encoded else { throw CaptureError.couldNotEncode }
        try await store(encoded.data, fileExtension: encoded.fileExtension, kind: .photo)
    }

    /// Takes `count` photos one after another and keeps each as its own shot.
    private func runBurst(_ count: Int) async throws {
        try await countdown(timerSeconds)
        phase = .capturing
        let hub = camera.engine.hub
        let context = camera.engine.ciContext
        let clock = ContinuousClock()

        if flashEnabled {
            // One steady light for the whole burst. A flash for every photo would flicker.
            await flash.fire(on: NSApp.mainWindow?.screen)
            await waitForFlashLitFrame()
        }
        // The stage blinks once, at the start. The dots and the shutter sound mark each photo after that.
        withAnimation(.easeOut(duration: 0.06)) { stageFlash = true }

        // Each photo is the frame the preview is showing, like a single photo with no larger still to wait
        // for. It is encoded as soon as it is taken, so a burst never holds more than one frame of the camera's.
        let note = ShotNote(source: .videoFrame, settings: pictureSettings.items)
        var photos: [(data: Data, fileExtension: String)] = []
        var lastSequence: UInt64?
        for index in 0..<count {
            let started = clock.now
            // Never the same frame twice, even from a camera slower than the burst.
            let deadline = started + .milliseconds(250)
            while hub.snapshot().sequence == lastSequence, clock.now < deadline {
                try await Task.sleep(for: .milliseconds(8))
            }
            let snapshot = hub.snapshot()
            guard let frame = snapshot.image else { throw CaptureError.noFrame }
            lastSequence = snapshot.sequence
            sounds.play(.shutter)
            withAnimation(.snappy(duration: 0.15)) { burstShotsTaken = index + 1 }
            if index == 0 {
                Log.capture.notice("burst of \(count) from the preview frame, \(Int(frame.extent.width))x\(Int(frame.extent.height))")
            }
            let image = frame.transformed(by: CGAffineTransform(translationX: -frame.extent.minX, y: -frame.extent.minY))
            let encoded = await Task.detached(priority: .userInitiated) {
                StillProcessor.encode(image, context: context, note: note)
            }.value
            guard let encoded else { throw CaptureError.couldNotEncode }
            photos.append(encoded)
            // The blink fades once the first photo is in hand, so it has been on screen for a moment.
            if index == 0 {
                withAnimation(.easeOut(duration: 0.45)) { stageFlash = false }
            }
            if index < count - 1 {
                try await Task.sleep(until: started + Burst.interval, clock: clock)
            }
        }
        flash.release()
        withAnimation(.snappy) { phase = .finishing }
        // Stored in the order taken, so they sit in that order among the shots.
        for photo in photos {
            try await store(photo.data, fileExtension: photo.fileExtension, kind: .photo)
        }
    }

    private func runStrip() async throws {
        var shots: [CGImage] = []
        let context = camera.engine.ciContext
        var note = ShotNote(source: .videoFrames)
        for index in 0..<Self.shotsPerStrip {
            // With the coach on, each shot gets its own pose idea, shown during its countdown.
            coach.poseForStripShot()
            // Time to get in place for the first shot, then a short beat to change pose for each of the rest.
            try await countdown(index == 0 ? max(timerSeconds, 3) : 2)
            phase = .capturing
            // A strip's photos are 1200 pixels wide, which a frame of the video already fills.
            if index == 0 { note.settings = pictureSettings.items }
            let image = try await takeStill(fullSize: false).image
            let shot = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                let scale = CIFilter.lanczosScaleTransform()
                scale.inputImage = image
                scale.scale = Float(min(1, 1200 / max(image.extent.width, 1)))
                scale.aspectRatio = 1
                let output = scale.outputImage ?? image
                return context.createCGImage(output, from: output.extent, format: .RGBA8, colorSpace: StillProcessor.workingSpace)
            }.value
            guard let shot else { throw CaptureError.couldNotEncode }
            shots.append(shot)
            withAnimation(.snappy) { stripShotsTaken = index + 1 }
        }
        withAnimation(.snappy) { phase = .finishing }
        let layout = stripLayout
        let finalNote = note
        let encoded = await Task.detached(priority: .userInitiated) { () -> (data: Data, fileExtension: String)? in
            guard let sheet = StillProcessor.composeSheet(shots, layout: layout, date: Date()) else { return nil }
            return StillProcessor.encode(sheet, note: finalNote)
        }.value
        guard let encoded else { throw CaptureError.couldNotEncode }
        try await store(encoded.data, fileExtension: encoded.fileExtension, kind: .photo)
    }

    private func runVideo() async throws {
        try await countdown(timerSeconds)
        let url = try stagingURL(fileExtension: "mov")
        sounds.play(.beginRecording)
        // Lets the start sound finish before the microphone is being recorded.
        try await Task.sleep(for: .milliseconds(soundsEnabled ? 350 : 0))
        camera.engine.startRecording(to: url)
        recordingStarted = Date()
        withAnimation(.snappy) { phase = .recording }
    }

    private func stopRecording() {
        guard phase == .recording else { return }
        withAnimation(.snappy) { phase = .finishing }
        Task {
            let url = await camera.engine.stopRecording()
            sounds.play(.endRecording)
            recordingStarted = nil
            if let url {
                let id = await library.add(fileAt: url, kind: .video)
                reportSave(id)
            } else {
                show("That recording was too short to keep.", symbol: "exclamationmark.triangle.fill")
            }
            withAnimation(.snappy) { phase = .idle }
        }
    }

    // MARK: Sizes

    /// The sizes the label on the stage shows.
    var shotSizes: ShotSizes {
        let kind: ShotSizes.Kind = switch mode {
        case .video: .video
        case .strip: .strip
        case .photo: takesBurst ? .burst(burstCount) : .photo
        }
        return ShotSizes(kind: kind, liveWhole: camera.sourceSize, ratio: camera.shotRatio, enlargement: camera.enlargement,
                         lensZoom: camera.lensZoomFactor, fullSize: fullSizeOutlook, stripLayout: stripLayout)
    }

    /// Which of the phone's cameras makes the picture, and the video effects on it, for the size label.
    var pictureSettings: PictureSettings {
        var lens = PictureSettings.Lens.unknown
        if camera.usesLensZoom {
            let zoom = camera.zoom
            lens = ShotZoom.lensSetting(for: zoom, hasUltraWide: camera.lensHasUltraWide).ultraWide ? .ultraWide(zoom: zoom) : .main(zoom: zoom)
        }
        return PictureSettings(lens: lens, effects: camera.systemEffects, isPhone: camera.activeCamera?.kind == .continuity)
    }

    /// What the camera's full-size photo will be for the next photo.
    private var fullSizeOutlook: ShotSizes.FullSize {
        let whole: CGSize
        switch camera.fullSizeOffer {
        case .none:
            return .off(nil)
        case .phoneRefused:
            return .off(highResolutionStills ? "the phone sent no full-size photo" : "Larger Stills is off in Settings")
        case .listed(let size):
            whole = size
        case .phone:
            let live = camera.sourceSize
            whole = ShotSizes.phoneEstimate(liveAspect: live.height > 0 ? live.width / live.height : 16.0 / 9)
        }
        guard highResolutionStills else { return .off("Larger Stills is off in Settings") }
        let effects = camera.systemEffects.videoOnlyEffects
        if !effects.isEmpty { return .videoEffects(effects) }
        guard let key = fullSizeKey, let known = fullSizeResults[key] else { return .on(whole: whole, known: false) }
        if known == "none" { return .noMatch }
        let parts = known.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return .on(whole: whole, known: false) }
        return .on(whole: CGSize(width: parts[0], height: parts[1]), known: true)
    }

    private var fullSizeKey: String? {
        camera.activeCameraID.map { "\($0) \(camera.lensName)" }
    }

    /// Keeps what a full-size photo turned out to be, so the label can say it for the next one.
    private func learn(from still: StillProcessor.MatchedStill, lensZoom: CGFloat) {
        guard let key = fullSizeKey else { return }
        if let whole = still.whole {
            // The lens's whole picture: a zoomed photo holds the zoom less of it.
            fullSizeResults[key] = "\(Int((whole.width * lensZoom).rounded()))x\(Int((whole.height * lensZoom).rounded()))"
        } else if still.matched == false {
            fullSizeResults[key] = "none"
        }
    }

    /// One finished still, mirrored and with the effect, exactly as the preview showed it. With `fullSize`, the
    /// camera's own full-size photo is used when it has one, and `fromCamera` says whether it was.
    private func takeStill(fullSize: Bool = true) async throws -> (image: CIImage, fromCamera: Bool) {
        // The shot is the frame the preview is showing, so it is exactly what was seen.
        // The camera's own still replaces it only when it shows the same picture, and never while Center Stage,
        // Portrait, Studio Light or Background is on, because the still would not carry those.
        let usesCameraStill = fullSize && highResolutionStills && !isDemo && camera.engine.offersLargerStills && !camera.systemEffects.anyActive

        if flashEnabled {
            await flash.fire(on: NSApp.mainWindow?.screen)
            // Frames take a moment to arrive, and the one saved must have been exposed under the flash. The
            // camera's still is compared with that frame, and replaced by it if they differ.
            await waitForFlashLitFrame()
        }
        sounds.play(.shutter)
        withAnimation(.easeOut(duration: 0.06)) { stageFlash = true }
        defer {
            flash.release()
            withAnimation(.easeOut(duration: 0.45)) { stageFlash = false }
        }

        // The frame at the press: the shot if the camera's still is not used.
        let pressed = camera.engine.hub.snapshot()
        if usesCameraStill, let reference = pressed.source {
            let mirrored = camera.mirrorsOutput
            let effect = camera.effect
            let ratio = camera.shotRatio
            let zoom = camera.enlargement
            let lensZoom = camera.lensZoomFactor
            let context = camera.engine.ciContext
            defer { camera.refreshFullSizeOffer() }
            do {
                let data = try await camera.engine.capturePhoto()
                let still = await Task.detached(priority: .userInitiated) {
                    StillProcessor.matchedImage(fromPhotoData: data, reference: reference, lensZoom: lensZoom, mirrored: mirrored,
                                                effect: effect, ratio: ratio, zoom: zoom, context: context)
                }.value
                learn(from: still, lensZoom: lensZoom)
                if let image = still.image {
                    Log.capture.notice("shot from the camera's still, \(Int(image.extent.width))x\(Int(image.extent.height)): \(still.note, privacy: .public)")
                    return (image, true)
                }
                Log.capture.notice("camera still not used: \(still.note, privacy: .public)")
            } catch {
                Log.capture.notice("camera still not used: \(error.localizedDescription, privacy: .public)")
            }
        }
        guard let frame = pressed.image ?? camera.engine.hub.snapshot().image else { throw CaptureError.noFrame }
        Log.capture.notice("shot from the preview frame, \(Int(frame.extent.width))x\(Int(frame.extent.height))")
        return (frame.transformed(by: CGAffineTransform(translationX: -frame.extent.minX, y: -frame.extent.minY)), false)
    }

    /// Gives the camera a quarter of a second under the flash, then waits for the next frame to come in.
    private func waitForFlashLitFrame() async {
        try? await Task.sleep(for: .milliseconds(250))
        let hub = camera.engine.hub
        let before = hub.snapshot().sequence
        let deadline = ContinuousClock.now + .milliseconds(250)
        while hub.snapshot().sequence == before, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func store(_ data: Data, fileExtension: String, kind: LibraryItem.Kind) async throws {
        let url = try stagingURL(fileExtension: fileExtension)
        try data.write(to: url, options: .atomic)
        let id = await library.add(fileAt: url, kind: kind)
        reportSave(id)
    }

    private func reportSave(_ id: LibraryItem.ID?) {
        guard id == nil else { return }
        if library.storage == .photos {
            show("Photos didn't take that shot. It's in Pictures › Booth.", symbol: "exclamationmark.triangle.fill")
        } else {
            show("Couldn't save that shot.", symbol: "exclamationmark.triangle.fill")
        }
    }

    private func stagingURL(fileExtension: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Booth Staging", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return ShotName.uniqueURL(in: folder, name: ShotName.make(fileExtension: fileExtension))
    }

    enum CaptureError: LocalizedError {
        case noFrame
        case couldNotEncode

        var errorDescription: String? {
            switch self {
            case .noFrame: "The camera hasn't sent a picture yet."
            case .couldNotEncode: "Couldn't save that shot."
            }
        }
    }

    // MARK: Modes

    private func modeChanged() {
        cancelCapture()
        selectedID = nil
        showsGrid = false
        gridCursorID = nil
        camera.isVideoMode = mode == .video
        camera.demoSetWide(mode == .video)
        if mode == .video {
            Task { await prepareMicrophone() }
        }
    }

    /// Asks for the microphone the first time video is chosen. Without it, videos are silent.
    private func prepareMicrophone() async {
        guard !isDemo else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            camera.microphoneAllowed = true
        case .notDetermined:
            camera.microphoneAllowed = await AVCaptureDevice.requestAccess(for: .audio)
        default:
            camera.microphoneAllowed = false
            if !warnedAboutMicrophone {
                warnedAboutMicrophone = true
                show("Videos will be silent until the microphone is allowed in System Settings.", symbol: "mic.slash.fill")
            }
        }
    }

    // MARK: Effects

    func choose(_ effect: Effect) {
        camera.effect = effect
    }

    /// While the effects shelf is open, redraws its thumbnails from the live picture a few times a second.
    private func restartEffectPreviews() {
        previewTask?.cancel()
        guard shelf == .effects else { return }
        previewTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let plain = self.camera.engine.hub.snapshot().plain {
                    let context = self.camera.engine.ciContext
                    let rendered = await Task.detached(priority: .utility) {
                        AppModel.renderEffectPreviews(from: plain, context: context)
                    }.value
                    if Task.isCancelled { return }
                    self.effectPreviews = rendered
                }
                try? await Task.sleep(for: .milliseconds(350))
            }
        }
    }

    nonisolated static func renderEffectPreviews(from plain: CIImage, context: CIContext) -> [Effect: CGImage] {
        let target = CGRect(x: 0, y: 0, width: 192, height: 144)
        // Shrink once, so the effects each work on a tiny picture and not on the full frame.
        guard let base = context.createCGImage(plain.filling(target), from: target) else { return [:] }
        let small = CIImage(cgImage: base)
        var result: [Effect: CGImage] = [.none: base]
        for effect in Effect.allCases where effect != .none {
            if let image = context.createCGImage(effect.apply(to: small), from: target) {
                result[effect] = image
            }
        }
        return result
    }

    // MARK: Toasts

    func show(_ text: String, symbol: String) {
        toastTask?.cancel()
        withAnimation(.snappy) { toast = Toast(text: text, symbol: symbol) }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { self?.toast = nil }
        }
    }
}
