import AVFoundation
import CoreImage

/// Writes processed frames, with the effect already applied, and microphone audio to a movie file.
///
/// Used only from the capture engine's sample queue.
final class MovieRecorder {
    let url: URL
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audioInput: AVAssetWriterInput?
    private let size: CGSize
    private let context: CIContext
    private let colorSpace = CGColorSpace(name: CGColorSpace.itur_709)!
    private var hasStarted = false

    init(url: URL, frameSize: CGSize, audioSettings: [String: Any]?, context: CIContext) throws {
        self.url = url
        self.context = context
        // Encoders want even dimensions.
        let width = max(2, Int(frameSize.width) / 2 * 2)
        let height = max(2, Int(frameSize.height) / 2 * 2)
        size = CGSize(width: width, height: height)

        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: width * height * 6,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        guard writer.canAdd(videoInput) else { throw RecorderError.cannotAddInput }
        writer.add(videoInput)

        if let audioSettings {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
            } else {
                audioInput = nil
            }
        } else {
            audioInput = nil
        }

        guard writer.startWriting() else { throw writer.error ?? RecorderError.cannotStart }
    }

    func appendVideo(_ image: CIImage, at time: CMTime) {
        guard writer.status == .writing else { return }
        if !hasStarted {
            writer.startSession(atSourceTime: time)
            hasStarted = true
        }
        guard videoInput.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
        var created: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created)
        guard let buffer = created else { return }
        let bounds = CGRect(origin: .zero, size: size)
        context.render(image.filling(bounds), to: buffer, bounds: bounds, colorSpace: colorSpace)
        adaptor.append(buffer, withPresentationTime: time)
    }

    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        // Audio that arrives before the first video frame would start the movie with a black gap.
        guard hasStarted, writer.status == .writing, let audioInput, audioInput.isReadyForMoreMediaData else { return }
        audioInput.append(sampleBuffer)
    }

    /// Finishes the file. Calls back with the URL, or nil if nothing usable was written.
    func finish(_ completion: @escaping @Sendable (URL?) -> Void) {
        guard hasStarted, writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            completion(nil)
            return
        }
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        let writer = writer
        let url = url
        writer.finishWriting {
            completion(writer.status == .completed ? url : nil)
        }
    }

    enum RecorderError: Error {
        case cannotAddInput
        case cannotStart
    }
}
