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

    /// The system-wide video effects, which only the user can switch, in Control Center.
    struct SystemEffects: Equatable {
        var centerStageSupported = false
        var centerStage = false
        var portrait = false
        var studioLight = false

        var anyActive: Bool { centerStage || portrait || studioLight }
    }

    private(set) var status: Status = .starting
    private(set) var cameras: [CameraDevice] = []
    private(set) var microphones: [Microphone] = []
    private(set) var activeCameraID: String?
    /// The shape of the live picture as shown, after the cut to `shotRatio`.
    private(set) var aspectRatio: CGFloat = 4.0 / 3.0
    /// The size of the camera's whole picture, before the cut. Zero until frames arrive.
    private(set) var sourceSize: CGSize = .zero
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

    /// How far the picture is zoomed in, from 1 for the whole picture to `ShotZoom.range.upperBound`.
    /// The zoom is made on every frame, like the cut, so what is saved is what the preview shows.
    /// It is not remembered: Booth always opens on the whole picture, so a zoom left on never surprises later.
    var zoom: CGFloat = 1 {
        didSet {
            guard zoom != oldValue else { return }
            engine.setZoom(zoom)
        }
    }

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
            withAnimation(.smooth(duration: 0.35)) {
                self.aspectRatio = size.width / size.height
                self.hasFrames = true
            }
            self.sourceSize = whole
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
            forVideo: isVideoMode
        )
        engine.apply(configuration) { [weak self] error in
            guard let self else { return }
            if let error {
                self.status = .failed(error.localizedDescription)
            } else if self.hasFrames {
                self.status = .running
            }
            self.refreshSystemEffects()
        }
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
        let effects = SystemEffects(
            centerStageSupported: device.activeFormat.isCenterStageSupported,
            centerStage: device.isCenterStageActive,
            portrait: device.isPortraitEffectActive,
            studioLight: device.isStudioLightActive
        )
        // Center Stage reframes the picture by itself, so the log says when it is on.
        if effects != systemEffects {
            Log.capture.notice("video effects: center stage \(effects.centerStage ? "on" : "off"), portrait \(effects.portrait ? "on" : "off"), studio light \(effects.studioLight ? "on" : "off")")
        }
        systemEffects = effects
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
        systemEffects = SystemEffects(centerStageSupported: true, centerStage: false, portrait: true, studioLight: false)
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

/// Watches the properties that live on the `AVCaptureDevice` class itself, which Swift key paths cannot observe.
private final class DeviceClassObserver: NSObject {
    private static let keyPaths = ["systemPreferredCamera", "centerStageEnabled", "portraitEffectEnabled", "studioLightEnabled"]
    private let handler: @Sendable (String) -> Void

    init(handler: @escaping @Sendable (String) -> Void) {
        self.handler = handler
        super.init()
        for keyPath in Self.keyPaths {
            AVCaptureDevice.self.addObserver(self, forKeyPath: keyPath, options: [.new], context: nil)
        }
    }

    deinit {
        for keyPath in Self.keyPaths {
            AVCaptureDevice.self.removeObserver(self, forKeyPath: keyPath)
        }
    }

    // swiftlint:disable:next block_based_kvo
    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        if let keyPath { handler(keyPath) }
    }
}
