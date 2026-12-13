import AVFoundation
import CoreImage

/// Owns the capture session: which camera and microphone feed it, the frames it hands to the preview,
/// full-resolution photos, and movie recording.
///
/// All session changes run on `sessionQueue`. Frames and audio arrive on `sampleQueue`.
final class CaptureEngine: NSObject, @unchecked Sendable {
    struct Configuration: Equatable {
        var cameraID: String?
        var microphoneID: String?
        var wantsAudio = false
        /// Video uses the 16:9 movie preset. Photos use the photo preset, which gives the sharpest stills.
        var forVideo = false
    }

    enum EngineError: LocalizedError {
        case notReady
        case timedOut
        case noPhotoData

        var errorDescription: String? {
            switch self {
            case .notReady: "The camera isn't ready yet."
            case .timedOut: "The camera took too long to answer."
            case .noPhotoData: "The camera returned an empty photo."
            }
        }
    }

    let hub = FrameHub()
    /// Shared by the recorder and the still processor. Core Image contexts are safe to use from any thread.
    let ciContext = CIContext(options: [.cacheIntermediates: false, .name: "Booth.output"])

    /// Called on the main queue when the size of incoming frames changes: first the size of the frames as shown,
    /// cut to the chosen shape, then the size of the camera's whole picture.
    var onFrameSize: (@MainActor (_ shown: CGSize, _ whole: CGSize) -> Void)?
    /// Called on the main queue when the session stops by itself, with a message to show.
    var onProblem: (@MainActor (String) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.pats.booth.session")
    private let sampleQueue = DispatchQueue(label: "com.pats.booth.samples", qos: .userInteractive)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var photoDelegates: [Int64: PhotoDelegate] = [:]
    private var observers: [NSObjectProtocol] = []

    // Read on the sample queue for every frame, written from the main thread.
    private let stateLock = NSLock()
    private var effect: Effect = .none
    private var isMirrored = true
    private var ratio: ShotRatio = .full
    private var zoom: CGFloat = 1
    private var largerStills = false

    /// Whether the camera's own still is larger than its live picture. Only then is the still worth taking:
    /// one the same size adds no detail, and an iPhone's comes back framed differently from the preview.
    var offersLargerStills: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return largerStills
    }

    // Touched only on the sample queue.
    private var recorder: MovieRecorder?
    private var pendingRecordingURL: URL?
    private var lastFrameSize: CGSize = .zero
    private var lastWholeSize: CGSize = .zero

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
            let message = error?.localizedDescription ?? "The camera stopped."
            MainActor.assumeIsolated { self?.onProblem?(message) }
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: Look

    func setEffect(_ effect: Effect) {
        stateLock.lock()
        self.effect = effect
        stateLock.unlock()
    }

    func setMirrored(_ mirrored: Bool) {
        stateLock.lock()
        isMirrored = mirrored
        stateLock.unlock()
    }

    /// The shape every frame is cut to before anything else sees it.
    func setRatio(_ ratio: ShotRatio) {
        stateLock.lock()
        self.ratio = ratio
        stateLock.unlock()
    }

    /// How far the middle of every frame is enlarged. 1 leaves the picture as the camera gave it.
    func setZoom(_ zoom: CGFloat) {
        stateLock.lock()
        self.zoom = zoom
        stateLock.unlock()
    }

    private func look() -> (effect: Effect, mirrored: Bool, ratio: ShotRatio, zoom: CGFloat) {
        stateLock.lock()
        defer { stateLock.unlock() }
        return (effect, isMirrored, ratio, zoom)
    }

    // MARK: Session

    /// Points the session at the configured devices and starts it. Calls back on the main queue.
    func apply(_ configuration: Configuration, completion: @escaping @MainActor (Error?) -> Void) {
        sessionQueue.async { [self] in
            var failure: Error?
            do {
                try configure(configuration)
                if videoInput != nil {
                    if !session.isRunning { session.startRunning() }
                } else if session.isRunning {
                    session.stopRunning()
                }
            } catch {
                failure = error
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(failure) } }
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
        hub.clear()
    }

    /// Lets go of the camera completely, as quitting does: the camera is taken out of the session and the
    /// session stops. The next `apply` takes the camera afresh. Calls back on the main queue.
    func releaseCamera(completion: @escaping @MainActor () -> Void) {
        sessionQueue.async { [self] in
            session.beginConfiguration()
            if let old = videoInput {
                session.removeInput(old)
                videoInput = nil
            }
            session.commitConfiguration()
            if session.isRunning { session.stopRunning() }
            hub.clear()
            forgetFrameSize()
            DispatchQueue.main.async { MainActor.assumeIsolated { completion() } }
        }
    }

    /// Makes the next frame report its size again, even if it is the size of the last one. A camera that has
    /// just been taken must say that its frames have started.
    private func forgetFrameSize() {
        sampleQueue.async { [self] in
            lastFrameSize = .zero
            lastWholeSize = .zero
        }
    }

    private func configure(_ configuration: Configuration) throws {
        do {
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            try configureInputsAndOutputs(configuration)
        }
        // The largest still size depends on the format the preset picked, which is known only after the commit.
        if let device = videoInput?.device {
            let sizes = device.activeFormat.supportedMaxPhotoDimensions
            if let largest = sizes.max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) {
                photoOutput.maxPhotoDimensions = largest
            }
            let video = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            let stills = sizes.map { "\($0.width)x\($0.height)" }.joined(separator: " ")
            let chosen = photoOutput.maxPhotoDimensions
            let larger = Int(chosen.width) * Int(chosen.height) > Int(video.width) * Int(video.height)
            stateLock.lock()
            largerStills = larger
            stateLock.unlock()
            Log.capture.notice("session: preset \(self.session.sessionPreset.rawValue, privacy: .public), camera format \(video.width)x\(video.height), stills offered \(stills, privacy: .public), still size asked \(chosen.width)x\(chosen.height)")
        }
    }

    private func configureInputsAndOutputs(_ configuration: Configuration) throws {

        // Camera.
        if videoInput?.device.uniqueID != configuration.cameraID {
            if let old = videoInput {
                session.removeInput(old)
                videoInput = nil
                hub.clear()
            }
            forgetFrameSize()
            if let id = configuration.cameraID, let device = AVCaptureDevice(uniqueID: id) {
                let input = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(input) else { throw EngineError.notReady }
                session.addInput(input)
                videoInput = input
            }
        }

        // Outputs are added once and kept.
        if !session.outputs.contains(videoOutput) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: sampleQueue)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        }
        if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }

        let preferred: AVCaptureSession.Preset = configuration.forVideo ? .high : .photo
        if session.sessionPreset != preferred {
            session.sessionPreset = session.canSetSessionPreset(preferred) ? preferred : .high
        }

        // Microphone, only while it is wanted, so the mic indicator stays off in photo modes.
        let wantedMic: AVCaptureDevice? = configuration.wantsAudio
            ? (configuration.microphoneID.flatMap { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .audio))
            : nil
        if audioInput?.device.uniqueID != wantedMic?.uniqueID {
            if let old = audioInput {
                session.removeInput(old)
                audioInput = nil
            }
            if let wantedMic, let input = try? AVCaptureDeviceInput(device: wantedMic), session.canAddInput(input) {
                session.addInput(input)
                audioInput = input
            }
        }
        if audioInput != nil {
            if !session.outputs.contains(audioOutput), session.canAddOutput(audioOutput) {
                audioOutput.setSampleBufferDelegate(self, queue: sampleQueue)
                session.addOutput(audioOutput)
            }
        } else if session.outputs.contains(audioOutput) {
            session.removeOutput(audioOutput)
        }

        // Mirroring is done when the frame is drawn, so every output starts from the same unflipped pixels.
        for output in [videoOutput, photoOutput] as [AVCaptureOutput] {
            guard let connection = output.connection(with: .video), connection.isVideoMirroringSupported else { continue }
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }

        photoOutput.maxPhotoQualityPrioritization = .quality
    }

    // MARK: Photos

    /// Takes a photo at the camera's full still resolution. The data has no mirroring or effect applied.
    func capturePhoto() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [self] in
                guard session.isRunning, photoOutput.connection(with: .video)?.isActive == true else {
                    continuation.resume(throwing: EngineError.notReady)
                    return
                }
                let settings: AVCapturePhotoSettings
                if photoOutput.availablePhotoCodecTypes.contains(.hevc) {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                } else if photoOutput.availablePhotoCodecTypes.contains(.jpeg) {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                } else {
                    settings = AVCapturePhotoSettings()
                }
                settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
                settings.photoQualityPrioritization = photoOutput.maxPhotoQualityPrioritization

                let id = settings.uniqueID
                let delegate = PhotoDelegate { [weak self] result in
                    self?.sessionQueue.async { self?.photoDelegates[id] = nil }
                    continuation.resume(with: result)
                }
                photoDelegates[id] = delegate
                photoOutput.capturePhoto(with: settings, delegate: delegate)
                // A camera that never answers must not leave the shutter stuck.
                sessionQueue.asyncAfter(deadline: .now() + 5) { delegate.finish(.failure(EngineError.timedOut)) }
            }
        }
    }

    // MARK: Recording

    /// Starts writing a movie at the next frame.
    func startRecording(to url: URL) {
        sampleQueue.async { [self] in
            guard recorder == nil else { return }
            pendingRecordingURL = url
        }
    }

    /// Stops the movie and returns its URL, or nil if no frames were written.
    func stopRecording() async -> URL? {
        await withCheckedContinuation { continuation in
            sampleQueue.async { [self] in
                pendingRecordingURL = nil
                guard let active = recorder else {
                    continuation.resume(returning: nil)
                    return
                }
                recorder = nil
                active.finish { continuation.resume(returning: $0) }
            }
        }
    }

    private func audioSettingsForRecording() -> [String: Any]? {
        guard session.outputs.contains(audioOutput), audioOutput.connection(with: .audio) != nil else { return nil }
        return audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov)
    }
}

// MARK: - Frames

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            recorder?.appendAudio(sampleBuffer)
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        ingest(CIImage(cvPixelBuffer: pixelBuffer), time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }

    /// Takes one frame from the camera, or from the demo feed, on the sample queue.
    func ingest(_ source: CIImage, time: CMTime) {
        let look = look()
        // The cut and the zoom come first, so the preview, the effect thumbnails, stills and the recorder all
        // get the same framing. Zoom enlarges the middle of the cut picture and keeps its size.
        let whole = source.extent.size
        let framed = source.cut(to: look.ratio).zoomed(by: look.zoom)
        let plain = look.mirrored ? framed.mirroredHorizontally() : framed
        let image = look.effect.apply(to: plain)
        hub.publish(image: image, plain: plain)

        let size = image.extent.size
        if size != lastFrameSize || whole != lastWholeSize {
            lastFrameSize = size
            lastWholeSize = whole
            Log.capture.notice("live frame \(Int(size.width))x\(Int(size.height)), from the camera's \(Int(whole.width))x\(Int(whole.height))")
            let handler = onFrameSize
            DispatchQueue.main.async { MainActor.assumeIsolated { handler?(size, whole) } }
        }

        if recorder == nil, let url = pendingRecordingURL {
            pendingRecordingURL = nil
            recorder = try? MovieRecorder(url: url, frameSize: size, audioSettings: audioSettingsForRecording(), context: ciContext)
        }
        recorder?.appendVideo(image, at: time)
    }

    /// Runs `work` on the queue frames arrive on. The demo feed uses this to stand in for a camera.
    func onSampleQueue(_ work: @escaping @Sendable () -> Void) {
        sampleQueue.async(execute: work)
    }
}

// MARK: - Photo delegate

/// Receives one photo and reports it once, whichever comes first: the photo, an error or the timeout.
private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var completion: ((Result<Data, Error>) -> Void)?

    init(completion: @escaping (Result<Data, Error>) -> Void) {
        self.completion = completion
    }

    func finish(_ result: Result<Data, Error>) {
        lock.lock()
        let handler = completion
        completion = nil
        lock.unlock()
        handler?(result)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            finish(.failure(error))
        } else if let data = photo.fileDataRepresentation() {
            let size = photo.resolvedSettings.photoDimensions
            Log.capture.notice("camera still \(size.width)x\(size.height), \(data.count) bytes")
            finish(.success(data))
        } else {
            finish(.failure(CaptureEngine.EngineError.noPhotoData))
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
