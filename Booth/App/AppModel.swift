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
    static let shotsPerStrip = 4

    let camera: CameraModel
    let library: Library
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
        didSet { defaults.set(highResolutionStills, forKey: Keys.highResolution) }
    }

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

    private(set) var phase: Phase = .idle
    private(set) var stripShotsTaken = 0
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
        static let stripLayout = "stripLayout"
        static let sounds = "sounds"
    }

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        let isDemo = arguments.contains("--demo")
        self.isDemo = isDemo
        let defaults = isDemo ? (UserDefaults(suiteName: "com.pats.booth.demo") ?? .standard) : UserDefaults.standard
        self.defaults = defaults

        camera = CameraModel(defaults: defaults, isDemo: isDemo)
        if isDemo {
            let folder = ProcessInfo.processInfo.environment["BOOTH_DEMO_FOLDER"].map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("Booth Demo", isDirectory: true)
            library = Library(defaults: defaults, folder: folder, photosAvailable: false)
        } else {
            library = Library(defaults: defaults)
        }

        mode = Mode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .photo
        timerSeconds = defaults.object(forKey: Keys.timer) as? Int ?? 3
        flashEnabled = defaults.object(forKey: Keys.flash) as? Bool ?? true
        highResolutionStills = defaults.object(forKey: Keys.highResolution) as? Bool ?? true
        stripLayout = StripLayout(rawValue: defaults.string(forKey: Keys.stripLayout) ?? "") ?? .strip
        soundsEnabled = defaults.object(forKey: Keys.sounds) as? Bool ?? true
        sounds.isEnabled = soundsEnabled
        camera.isVideoMode = mode == .video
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

    var isBusy: Bool { phase != .idle }

    func select(_ item: LibraryItem?) {
        guard !isBusy else { return }
        withAnimation(.smooth(duration: 0.3)) { selectedID = item?.id }
    }

    /// The player of the video being looked at, if there is one. The viewer sets it so Space can play and pause.
    @ObservationIgnored weak var viewerPlayer: AVPlayer?

    /// Space is a second shutter key: it takes the photo, starts the strip, starts and stops a recording.
    /// While a video is being looked at, it plays and pauses that video instead, as Space does everywhere on a Mac.
    func space() {
        if selectedItem?.kind == .video, let player = viewerPlayer {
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
        if selectedID != nil { backToCamera() }
        withAnimation(.snappy(duration: 0.3)) { self.mode = mode }
        return true
    }

    func backToCamera() {
        withAnimation(.smooth(duration: 0.3)) { selectedID = nil }
    }

    /// Moves through the filmstrip. From the live preview, stepping forward opens the newest shot.
    func step(_ offset: Int) {
        guard !isBusy, !library.items.isEmpty else { return }
        guard let current = selectedItem, let index = library.items.firstIndex(of: current) else {
            if offset > 0 { select(library.items.first) }
            return
        }
        let next = index + offset
        if next < 0 {
            backToCamera()
        } else if next < library.items.count {
            select(library.items[next])
        }
    }

    func toggleFavorite(_ item: LibraryItem) {
        Task { await library.toggleFavorite(item) }
    }

    func delete(_ item: LibraryItem) {
        let items = library.items
        let index = items.firstIndex(of: item)
        Task {
            guard await library.delete(item) else { return }
            guard selectedID == item.id else { return }
            // Step to the neighbor, so deleting several in a row is one key press each.
            let neighbor = index.flatMap { i in items.indices.contains(i + 1) ? items[i + 1] : (i > 0 ? items[i - 1] : nil) }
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
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.writeObjects([url as NSURL])
            show("Copied", symbol: "doc.on.doc.fill")
        }
    }

    // MARK: Shutter

    /// The one big button. What it does depends on what is happening.
    func shutter() {
        if selectedID != nil {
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

    /// Backs out of whatever is in the way: a countdown, then a shot being looked at, then the effects shelf.
    /// Backs out of whatever is in the way: a countdown, a shot being looked at, the effects shelf.
    /// Says whether there was anything to back out of, so that Escape can go on to the system when there was not.
    @discardableResult
    func escape() -> Bool {
        if case .countdown = phase {
            cancelCapture()
        } else if selectedID != nil {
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
        try await countdown(timerSeconds)
        phase = .capturing
        let image = try await takeStill()
        let context = camera.engine.ciContext
        let encoded = await Task.detached(priority: .userInitiated) {
            StillProcessor.encode(image, context: context)
        }.value
        guard let encoded else { throw CaptureError.couldNotEncode }
        try await store(encoded.data, fileExtension: encoded.fileExtension, kind: .photo)
    }

    private func runStrip() async throws {
        var shots: [CGImage] = []
        let context = camera.engine.ciContext
        for index in 0..<Self.shotsPerStrip {
            // Time to get in place for the first shot, then a short beat to change pose for each of the rest.
            try await countdown(index == 0 ? max(timerSeconds, 3) : 2)
            phase = .capturing
            let image = try await takeStill()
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
        let encoded = await Task.detached(priority: .userInitiated) { () -> (data: Data, fileExtension: String)? in
            guard let sheet = StillProcessor.composeSheet(shots, layout: layout, date: Date()) else { return nil }
            return StillProcessor.encode(sheet)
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

    /// One finished still, mirrored and with the effect, exactly as the preview showed it.
    private func takeStill() async throws -> CIImage {
        // The shot is the frame the preview is showing, so it is exactly what was seen.
        // The camera's own still replaces it only when it is larger than the live picture, and never while
        // Center Stage, Portrait or Studio Light is on, because the still might not carry those.
        let usesCameraStill = highResolutionStills && !isDemo && camera.engine.offersLargerStills && !camera.systemEffects.anyActive

        if flashEnabled {
            await flash.fire(on: NSApp.mainWindow?.screen)
            // Frames take a moment to arrive, and the one saved must have been exposed under the flash.
            if !usesCameraStill { await waitForFlashLitFrame() }
        }
        sounds.play(.shutter)
        withAnimation(.easeOut(duration: 0.06)) { stageFlash = true }
        defer {
            flash.release()
            withAnimation(.easeOut(duration: 0.45)) { stageFlash = false }
        }

        if usesCameraStill {
            let mirrored = camera.mirrorsOutput
            let effect = camera.effect
            if let data = try? await camera.engine.capturePhoto() {
                let image = await Task.detached(priority: .userInitiated) {
                    StillProcessor.image(fromPhotoData: data, mirrored: mirrored, effect: effect)
                }.value
                if let image {
                    Log.capture.notice("shot from the camera's still, \(Int(image.extent.width))x\(Int(image.extent.height))")
                    return image
                }
            }
        }
        guard let frame = camera.engine.hub.snapshot().image else { throw CaptureError.noFrame }
        Log.capture.notice("shot from the preview frame, \(Int(frame.extent.width))x\(Int(frame.extent.height))")
        return frame.transformed(by: CGAffineTransform(translationX: -frame.extent.minX, y: -frame.extent.minY))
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
