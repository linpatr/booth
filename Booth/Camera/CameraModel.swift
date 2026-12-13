import AVFoundation
import Observation
import SwiftUI

/// What the interface knows about the camera: which cameras exist, which one is live, and whether frames are flowing.
@MainActor
@Observable
final class CameraModel {
    enum Status: Equatable {
        case needsPermission
        case denied
        case noCamera
        case starting
        case running
        case failed(String)
    }

    private(set) var status: Status = .starting
    private(set) var cameras: [CameraDevice] = []
    private(set) var microphones: [Microphone] = []
    private(set) var activeCameraID: String?
    /// The shape of the live picture as shown, after the cut to `shotRatio`.
    private(set) var aspectRatio: CGFloat = 4.0 / 3.0
    /// The size of the camera's whole picture, before the cut. Zero until frames arrive.
    private(set) var sourceSize: CGSize = .zero
    /// What larger photo the camera offers. Read again after every photo, which can change it.
    private(set) var fullSizeOffer: CaptureEngine.FullSizeOffer = .none
    private(set) var hasFrames = false
    private(set) var systemEffects = SystemEffects()
    /// Set when the chosen camera is away and another one is standing in.
    private(set) var standInNotice: String?

    var choice: CameraChoice {
        didSet {
            guard choice != oldValue else { return }
            defaults.set(choice.storage, forKey: Keys.choice)
            if isDemo {
                if case .device(let id) = choice { activeCameraID = id } else { activeCameraID = cameras.first?.id }
                return
            }
            if case .device(let id) = choice, let device = AVCaptureDevice(uniqueID: id) {
                // Tells macOS too, so other apps and the automatic choice remember it.
                AVCaptureDevice.userPreferredCamera = device
            }
            reconfigure()
        }
    }

    var microphoneID: String? {
        didSet {
            guard microphoneID != oldValue else { return }
            defaults.set(microphoneID, forKey: Keys.microphone)
            reconfigure()
        }
    }

    var isMirrored: Bool {
        didSet {
            defaults.set(isMirrored, forKey: Keys.mirrored)
            applyMirroring()
        }
    }

    var effect: Effect = .none {
        didSet { engine.setEffect(effect) }
    }

    /// The shape shots are cut to. The cut is made on every frame, so the preview shows it too.
    var shotRatio: ShotRatio {
        didSet {
            guard shotRatio != oldValue else { return }
            defaults.set(shotRatio.rawValue, forKey: Keys.shotRatio)
            engine.setRatio(shotRatio)
        }
    }

    /// How far the picture is zoomed, within `zoomScale`. 1 is the camera's usual whole picture.
    ///
    /// With an iPhone the phone's own lenses do the zooming (`usesLensZoom`), and the value is the camera's:
    /// Booth shows what the camera is set to and sets it when the zoom is changed here. With any other camera
    /// Booth enlarges the middle of every frame, and always opens on the whole picture.
    var zoom: CGFloat = 1 {
        didSet {
            guard zoom != oldValue else { return }
            engine.setZoom(enlargement)
            if usesLensZoom, !isAdoptingLens { sendLens() }
        }
    }

    /// True while the camera's own lenses do the zooming.
    private(set) var usesLensZoom = false
    /// True if the camera can also switch to an ultra wide lens, for a picture wider than its usual one.
    private(set) var lensHasUltraWide = false

    /// How far out and in the zoom goes with the live camera.
    var zoomScale: ShotZoom.Scale { usesLensZoom && lensHasUltraWide ? .wide : .standard }

    /// The part of the zoom Booth does itself by enlarging the picture: all of it, unless the lenses zoom.
    var enlargement: CGFloat { usesLensZoom ? 1 : zoom }

    /// How far the camera's own lens zooms its video, 1 when it does not. A camera still may be taken without it.
    var lensZoomFactor: CGFloat {
        guard usesLensZoom else { return 1 }
        return ShotZoom.lensSetting(for: zoom, hasUltraWide: lensHasUltraWide).factor
    }

    /// Called when the zoom was taken over from the camera, and not set here.
    @ObservationIgnored var onZoomAdopted: ((CGFloat) -> Void)?

    /// The shapes on offer for the live camera. The shape the camera already has is listed once, as the whole picture.
    var ratioChoices: [ShotRatio] { ShotRatio.choices(for: sourceSize) }

    /// Which of `ratioChoices` is in force.
    var ratioInForce: ShotRatio { shotRatio.resolved(for: sourceSize) }

    /// True in video mode: the session uses the movie preset and, if allowed, the microphone.
    var isVideoMode = false {
        didSet { if isVideoMode != oldValue { reconfigure() } }
    }

    var microphoneAllowed = false {
        didSet { if microphoneAllowed != oldValue { reconfigure() } }
    }

    /// Whether an iPhone is asked for its full-size photos (see `BoothPhoneStills`). Set from the
    /// "Larger stills" setting.
    var wantsFullSizeStills = true {
        didSet { if wantsFullSizeStills != oldValue { reconfigure() } }
    }

    let engine = CaptureEngine()
    let isDemo: Bool

    private let defaults: UserDefaults
    private var videoDiscovery: AVCaptureDevice.DiscoverySession?
    private var audioDiscovery: AVCaptureDevice.DiscoverySession?
    private var observations: [NSKeyValueObservation] = []
    private var classObserver: DeviceClassObserver?
    private var notificationTokens: [NSObjectProtocol] = []
    private var demoFeed: DemoFeed?
    private var isStarted = false
    private var isResetting = false
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var formatObservation: NSKeyValueObservation?
    private var rotationWatchedID: String?
    private var lensObserver: NamedKeyObserver?
    private var effectsObserver: NamedKeyObserver?
    private var isAdoptingLens = false
    private var lensSendTask: Task<Void, Never>?
    private var lensSettleTask: Task<Void, Never>?
    private var lastLensWrite = Date.distantPast
    private let lensQueue = DispatchQueue(label: "com.pats.booth.lens", qos: .userInitiated)

    private enum Keys {
        static let choice = "cameraChoice"
        static let microphone = "microphoneID"
        static let mirrored = "mirrorPreview"
        static let shotRatio = "shotRatio"
    }

    init(defaults: UserDefaults = .standard, isDemo: Bool = false) {
        self.defaults = defaults
        self.isDemo = isDemo
        choice = CameraChoice(storage: defaults.string(forKey: Keys.choice))
        microphoneID = defaults.string(forKey: Keys.microphone)
        isMirrored = defaults.object(forKey: Keys.mirrored) as? Bool ?? true
        shotRatio = ShotRatio(rawValue: defaults.string(forKey: Keys.shotRatio) ?? "") ?? .full
        engine.setRatio(shotRatio)

        engine.onFrameSize = { [weak self] size, whole in
            guard let self, size.width > 0, size.height > 0 else { return }
            // The size first: views that appear with the first frame read it.
            self.sourceSize = whole
            withAnimation(.smooth(duration: 0.35)) {
                self.aspectRatio = size.width / size.height
                self.hasFrames = true
            }
            if self.status == .starting { self.status = .running }
        }
        engine.onProblem = { [weak self] message in
            self?.status = .failed(message)
        }
    }

    // MARK: Lifecycle

    /// Asks for the camera if needed, then starts the live preview.
    func start() async {
        guard !isStarted else { return }
        if isDemo {
            isStarted = true
            startDemo()
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            status = .needsPermission
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                status = .denied
                return
            }
        default:
            status = .denied
            return
        }
        isStarted = true
        // Lets Booth offer its own Center Stage switch next to the one in Control Center.
        AVCaptureDevice.centerStageControlMode = .cooperative
        beginDiscovery()
        reconfigure()
    }

    /// Called when the user comes back from System Settings, in case they allowed the camera there.
    func retryIfNeeded() async {
        guard !isStarted, AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        await start()
    }

    func stop() {
        demoFeed?.stop()
        engine.stop()
    }

    /// Tries the camera again after it stopped.
    func restart() {
        if case .failed = status { status = .starting }
        reconfigure()
    }

    /// Lets go of the camera and takes it again, which is what quitting and reopening Booth does to it.
    ///
    /// An iPhone turned upright sends a closer picture, and it has been seen to keep sending that after it is
    /// turned back on its side. Taking the camera afresh brings the wide picture back.
    func resetCamera() {
        guard !isDemo, isStarted, activeCameraID != nil, !isResetting else { return }
        isResetting = true
        hasFrames = false
        status = .starting
        Log.capture.notice("camera reset: letting go of the camera")
        engine.releaseCamera { [weak self] in
            Task { @MainActor in
                // macOS keeps an iPhone's stream open for two seconds after its last user lets go, so that a
                // quick return finds it still running. Waiting longer makes the phone start a new stream.
                try? await Task.sleep(for: .milliseconds(3000))
                guard let self else { return }
                self.isResetting = false
                Log.capture.notice("camera reset: taking the camera again")
                self.reconfigure()
            }
        }
    }

    /// Logs how the camera says it is turned, now and whenever that changes, so the log shows whether macOS
    /// reports an iPhone being turned upright and back.
    private func watchRotation(ofCameraWithID id: String) {
        guard !isDemo, id != rotationWatchedID, let device = AVCaptureDevice(uniqueID: id) else { return }
        rotationWatchedID = id
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        rotationCoordinator = coordinator
        Log.capture.notice("camera turn: angle \(Int(coordinator.videoRotationAngleForHorizonLevelCapture)) at the start")
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { coordinator, _ in
            Log.capture.notice("camera turn: angle now \(Int(coordinator.videoRotationAngleForHorizonLevelCapture))")
        }
        // The picture a camera sends can also change without its size changing. The log shows whether the
        // camera switched to another of its formats when that happened.
        formatObservation = device.observe(\.activeFormat, options: [.initial, .new]) { device, _ in
            let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            Log.capture.notice("camera format: \(size.width)x\(size.height)")
        }
        // The effects come into force on the camera a moment after their switches change. Booth reads them
        // again when they do.
        effectsObserver = NamedKeyObserver(object: device, keyPaths: ["centerStageActive", "portraitEffectActive", "studioLightActive", "backgroundReplacementActive"]) { [weak self] in
            Task { @MainActor in self?.refreshSystemEffects() }
        }
        // The lens and its zoom can also be changed from the video menu in the menu bar. Booth follows.
        lensObserver = NamedKeyObserver(object: device, keyPaths: ["videoZoomFactor", "manualFramingDeviceType"]) { [weak self] in
            Task { @MainActor in self?.lensChangedElsewhere() }
        }
    }

    // MARK: Lens zoom

    /// Reads which lens the camera is on and how far it is zoomed, and takes that as Booth's zoom.
    /// With a camera that has no lens to set, or with Center Stage framing the picture, Booth zooms by enlarging.
    private func refreshLens() {
        guard !isDemo, let id = activeCameraID, let device = AVCaptureDevice(uniqueID: id),
              BoothLens.isOffered(by: device), !systemEffects.centerStage, !device.isCenterStageActive else {
            if usesLensZoom {
                usesLensZoom = false
                lensHasUltraWide = false
                adoptZoom(1)
                Log.capture.notice("lens: not on offer now, zoom is Booth's own")
            }
            return
        }
        let lens = BoothLens.lens(of: device)
        let factor = BoothLens.zoomFactor(of: device)
        guard lens > 0, factor > 0 else { return }
        if !usesLensZoom {
            Log.capture.notice("lens: on offer, ultra wide \(BoothLens.hasUltraWideLens(device) ? "yes" : "no", privacy: .public)")
        }
        usesLensZoom = true
        lensHasUltraWide = BoothLens.hasUltraWideLens(device)
        let setting = ShotZoom.LensSetting(ultraWide: lens == 2, factor: CGFloat(factor))
        adoptZoom(ShotZoom.clamped(ShotZoom.zoom(for: setting), in: zoomScale))
    }

    private func adoptZoom(_ value: CGFloat) {
        isAdoptingLens = true
        zoom = value
        isAdoptingLens = false
        engine.setZoom(enlargement)
        onZoomAdopted?(value)
    }

    /// The camera reported a new lens or zoom. Right after Booth's own change that is only an echo, and a
    /// late one would undo a pinch still in progress, so it is left to the read that follows every change.
    private func lensChangedElsewhere() {
        guard Date().timeIntervalSince(lastLensWrite) > 1 else { return }
        refreshLens()
    }

    /// Asks the camera for the lens and zoom that `zoom` stands for. Changes that come faster than the
    /// camera can take them, as in a pinch, are sent as one, with the latest value.
    private func sendLens() {
        lastLensWrite = Date()
        guard lensSendTask == nil else { return }
        lensSendTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(40))
            guard let self else { return }
            self.lensSendTask = nil
            guard self.usesLensZoom, let id = self.activeCameraID, let device = AVCaptureDevice(uniqueID: id) else { return }
            let zoom = self.zoom
            let setting = ShotZoom.lensSetting(for: zoom, hasUltraWide: self.lensHasUltraWide)
            self.lastLensWrite = Date()
            self.lensQueue.async {
                let done = BoothLens.setLens(setting.ultraWide ? 2 : 1, zoomFactor: Double(setting.factor), device: device)
                Log.capture.notice("lens: asked for \(ShotZoom.label(zoom), privacy: .public), \(setting.ultraWide ? "ultra wide" : "main", privacy: .public) lens at \(Double(setting.factor)), \(done ? "done" : "refused", privacy: .public)")
            }
            // Once the changes stop, read what the camera really ended up with.
            self.lensSettleTask?.cancel()
            self.lensSettleTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1200))
                guard let self, !Task.isCancelled, self.lensSendTask == nil else { return }
                self.refreshLens()
            }
        }
    }

    // MARK: Picking

    var activeCamera: CameraDevice? { cameras.first { $0.id == activeCameraID } }

    /// What the automatic choice would use right now.
    var automaticCamera: CameraDevice? {
        if let preferred = AVCaptureDevice.systemPreferredCamera, let match = cameras.first(where: { $0.id == preferred.uniqueID }) {
            return match
        }
        return cameras.min { $0.kind < $1.kind }
    }

    func isSelected(_ camera: CameraDevice) -> Bool {
        if case .device(let id) = choice { return id == camera.id }
        return false
    }

    // MARK: System video effects

    func setCenterStage(_ enabled: Bool) {
        guard systemEffects.centerStageSupported, !isDemo else { return }
        AVCaptureDevice.isCenterStageEnabled = enabled
        refreshSystemEffects()
    }

    /// Opens the system's Video Effects panel, where Portrait and Studio Light live.
    func showSystemEffectsPanel() {
        AVCaptureDevice.showSystemUserInterface(.videoEffects)
    }

    // MARK: Discovery

    private func beginDiscovery() {
        let video = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.continuityCamera, .builtInWideAngleCamera, .external, .deskViewCamera],
            mediaType: .video,
            position: .unspecified
        )
        let audio = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
        videoDiscovery = video
        audioDiscovery = audio

        observations.append(video.observe(\.devices, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.devicesChanged() }
        })
        observations.append(audio.observe(\.devices, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshMicrophones() }
        })
        notificationTokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshFromSystem() }
        })
        classObserver = DeviceClassObserver { [weak self] keyPath in
            Task { @MainActor in
                if keyPath == "systemPreferredCamera" {
                    self?.devicesChanged()
                } else {
                    self?.refreshSystemEffects()
                }
            }
        }
        refreshCameras()
        refreshMicrophones()
    }

    private func refreshCameras() {
        let devices = videoDiscovery?.devices ?? []
        cameras = devices
            .filter { $0.isConnected }
            .map(CameraDevice.init)
            .sorted { ($0.kind, $0.name) < ($1.kind, $1.name) }
    }

    private func refreshMicrophones() {
        microphones = (audioDiscovery?.devices ?? []).map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
        if let microphoneID, !microphones.contains(where: { $0.id == microphoneID }) {
            // The chosen microphone went away, so the session falls back to the default one until it returns.
            reconfigure()
        }
    }

    private func devicesChanged() {
        refreshCameras()
        reconfigure()
    }

    // MARK: Configuration

    private func resolveCamera() -> CameraDevice? {
        if case .device(let id) = choice, let chosen = cameras.first(where: { $0.id == id }) {
            return chosen
        }
        return automaticCamera
    }

    private func reconfigure() {
        guard isStarted, !isDemo else { return }
        let camera = resolveCamera()

        if case .device(let id) = choice, camera?.id != id {
            standInNotice = camera.map { "Your chosen camera isn't connected. Using \($0.name) for now." }
        } else {
            standInNotice = nil
        }

        guard let camera else {
            activeCameraID = nil
            hasFrames = false
            status = .noCamera
            engine.apply(.init()) { _ in }
            return
        }

        if camera.id != activeCameraID {
            activeCameraID = camera.id
            hasFrames = false
            status = .starting
        }
        applyMirroring()
        watchRotation(ofCameraWithID: camera.id)

        let configuration = CaptureEngine.Configuration(
            cameraID: camera.id,
            microphoneID: microphoneID,
            wantsAudio: isVideoMode && microphoneAllowed,
            forVideo: isVideoMode,
            wantsPhoneStills: wantsFullSizeStills
        )
        engine.apply(configuration) { [weak self] error in
            guard let self else { return }
            if let error {
                self.status = .failed(error.localizedDescription)
            } else if self.hasFrames {
                self.status = .running
            }
            self.refreshSystemEffects()
            self.refreshLens()
            self.refreshFullSizeOffer()
        }
    }

    func refreshFullSizeOffer() {
        let offer = isDemo ? .none : engine.fullSizeOffer
        if offer != fullSizeOffer { fullSizeOffer = offer }
    }

    /// Which of the camera's lenses is in use, for remembering what its full-size photos turned out to be.
    var lensName: String {
        guard usesLensZoom else { return "fixed" }
        return ShotZoom.lensSetting(for: zoom, hasUltraWide: lensHasUltraWide).ultraWide ? "ultra wide" : "main"
    }

    /// Whether the picture is flipped like a mirror, in the preview and in what is saved.
    var mirrorsOutput: Bool {
        guard !isDemo else { return false }
        return isMirrored && (activeCamera?.facesUser ?? true)
    }

    private func applyMirroring() {
        engine.setMirrored(mirrorsOutput)
    }

    private func refreshSystemEffects() {
        guard !isDemo, let id = activeCameraID, let device = AVCaptureDevice(uniqueID: id) else {
            systemEffects = SystemEffects()
            return
        }
        let supported = device.activeFormat.isCenterStageSupported
        let portrait = device.isPortraitEffectActive
        let studioLight = device.isStudioLightActive
        var edgeLight = false
        if #available(macOS 26.2, *) { edgeLight = AVCaptureDevice.isEdgeLightActive }
        let effects = SystemEffects(
            centerStageSupported: supported,
            centerStage: supported && AVCaptureDevice.isCenterStageEnabled,
            centerStageActive: device.isCenterStageActive,
            portrait: portrait,
            portraitAperture: portrait ? Self.effectSlider("backgroundBlurAperture") : nil,
            studioLight: studioLight,
            studioLightIntensity: studioLight ? Self.effectSlider("studioLightingIntensity") : nil,
            background: device.isBackgroundReplacementActive,
            edgeLight: edgeLight
        )
        guard effects != systemEffects else { return }
        // Center Stage reframes the picture by itself, so the log says when it is on.
        let aperture = effects.portraitAperture.map { " f/\($0)" } ?? ""
        let strength = effects.studioLightIntensity.map { " \($0)" } ?? ""
        Log.capture.notice("video effects: center stage \(effects.centerStage ? "on" : "off", privacy: .public) (framing \(effects.centerStageActive ? "yes" : "no", privacy: .public)), portrait \(effects.portrait ? "on" : "off", privacy: .public)\(aperture, privacy: .public), studio light \(effects.studioLight ? "on" : "off", privacy: .public)\(strength, privacy: .public), background \(effects.background ? "on" : "off", privacy: .public), edge light \(effects.edgeLight ? "on" : "off", privacy: .public)")
        systemEffects = effects
        // Center Stage frames the picture itself, so the lenses are not Booth's to set while it is on.
        refreshLens()
    }

    /// The setting of one of the sliders in the video menu: Portrait's blur or Studio Light's strength. macOS has
    /// them on the camera class but does not document them, so Booth reads one only if it is there.
    static func effectSlider(_ key: String) -> Float? {
        let cameras: AnyObject = AVCaptureDevice.self
        guard cameras.responds(to: NSSelectorFromString(key)) else { return nil }
        return (cameras.value(forKey: key) as? NSNumber)?.floatValue
    }

    /// Reads the effects and the lens again. Both can be changed in the menu bar's video menu while Booth is
    /// in the background.
    func refreshFromSystem() {
        guard !isDemo, isStarted else { return }
        refreshSystemEffects()
        refreshLens()
    }

    // MARK: Demo

    /// A stand-in feed and camera list, so the interface can be looked at without a camera or any permission.
    private func startDemo() {
        cameras = [
            CameraDevice(id: "demo.iphone", name: "iPhone Camera", kind: .continuity),
            CameraDevice(id: "demo.desk", name: "iPhone Desk View Camera", kind: .deskView),
            CameraDevice(id: "demo.studio", name: "Studio Display Camera", kind: .external),
        ]
        microphones = [Microphone(id: "demo.mic", name: "iPhone Microphone")]
        activeCameraID = "demo.iphone"
        systemEffects = SystemEffects(centerStageSupported: true, centerStage: false, portrait: true, portraitAperture: 2.8,
                                      studioLight: true, studioLightIntensity: 0.5)
        engine.setMirrored(false)
        let feed = DemoFeed(engine: engine)
        feed.isWide = isVideoMode
        feed.start()
        demoFeed = feed
    }

    func demoSetWide(_ wide: Bool) {
        demoFeed?.isWide = wide
    }
}

/// Watches properties of one object by name, for the ones that have no Swift key path.
private final class NamedKeyObserver: NSObject {
    private let object: NSObject
    private let keyPaths: [String]
    private let handler: @Sendable () -> Void

    init(object: NSObject, keyPaths: [String], handler: @escaping @Sendable () -> Void) {
        self.object = object
        // A yes-or-no property named "active" is read with "isActive".
        self.keyPaths = keyPaths.filter { key in
            let isForm = "is" + key.prefix(1).uppercased() + key.dropFirst()
            return object.responds(to: NSSelectorFromString(key)) || object.responds(to: NSSelectorFromString(isForm))
        }
        self.handler = handler
        super.init()
        for keyPath in self.keyPaths {
            object.addObserver(self, forKeyPath: keyPath, options: [.new], context: nil)
        }
    }

    deinit {
        for keyPath in keyPaths {
            object.removeObserver(self, forKeyPath: keyPath)
        }
    }

    // swiftlint:disable:next block_based_kvo
    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        handler()
    }
}

/// Watches the properties that live on the `AVCaptureDevice` class itself, which Swift key paths cannot observe.
private final class DeviceClassObserver: NSObject {
    /// The settings on the camera class. Edge Light came with macOS 26.2, and the sliders of Portrait and Studio
    /// Light are not documented, so each is watched only if the class has it.
    private let keyPaths: [String] = {
        let cameras: AnyObject = AVCaptureDevice.self
        let wanted = ["systemPreferredCamera", "centerStageEnabled", "portraitEffectEnabled", "studioLightEnabled",
                      "backgroundReplacementEnabled", "edgeLightEnabled", "edgeLightActive",
                      "backgroundBlurAperture", "studioLightingIntensity"]
        return wanted.filter { key in
            let isForm = "is" + key.prefix(1).uppercased() + key.dropFirst()
            return cameras.responds(to: NSSelectorFromString(key)) || cameras.responds(to: NSSelectorFromString(isForm))
        }
    }()
    private let handler: @Sendable (String) -> Void

    init(handler: @escaping @Sendable (String) -> Void) {
        self.handler = handler
        super.init()
        for keyPath in keyPaths {
            AVCaptureDevice.self.addObserver(self, forKeyPath: keyPath, options: [.new], context: nil)
        }
    }

    deinit {
        for keyPath in keyPaths {
            AVCaptureDevice.self.removeObserver(self, forKeyPath: keyPath)
        }
    }

    // swiftlint:disable:next block_based_kvo
    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if let keyPath { handler(keyPath) }
    }
}
