import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMedia
import Foundation

/// A moving, colorful picture that stands in for a camera when Booth is launched with `--demo`.
///
/// It goes through the same path as real frames, so effects, the preview, stills and recording all work on it.
final class DemoFeed: @unchecked Sendable {
    private let engine: CaptureEngine
    private var timer: DispatchSourceTimer?
    private let began = Date()
    private let lock = NSLock()
    private var wide = false

    var isWide: Bool {
        get { lock.lock(); defer { lock.unlock() }; return wide }
        set { lock.lock(); wide = newValue; lock.unlock() }
    }

    init(engine: CaptureEngine) {
        self.engine = engine
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        timer.schedule(deadline: .now(), repeating: 1.0 / 30.0)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let seconds = Date().timeIntervalSince(self.began)
            let size = self.isWide ? CGSize(width: 1920, height: 1080) : CGSize(width: 1920, height: 1440)
            let frame = Self.frame(at: seconds, size: size)
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            self.engine.onSampleQueue { self.engine.ingest(frame, time: time) }
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private static func frame(at t: Double, size: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: size)

        let sky = CIFilter.linearGradient()
        sky.point0 = CGPoint(x: 0, y: size.height)
        sky.point1 = CGPoint(x: size.width, y: 0)
        sky.color0 = CIColor(red: 0.98, green: 0.62, blue: 0.42)
        sky.color1 = CIColor(red: 0.30, green: 0.22, blue: 0.62)
        var image = (sky.outputImage ?? CIImage(color: .gray)).cropped(to: rect)

        func blob(_ color: CIColor, x: Double, y: Double, radius: Double) -> CIImage {
            let f = CIFilter.radialGradient()
            f.center = CGPoint(x: size.width * x, y: size.height * y)
            f.radius0 = Float(radius * 0.25)
            f.radius1 = Float(radius)
            f.color0 = color
            f.color1 = CIColor(red: color.red, green: color.green, blue: color.blue, alpha: 0)
            return (f.outputImage ?? CIImage.empty()).cropped(to: rect)
        }

        let short = Double(min(size.width, size.height))
        image = blob(CIColor(red: 1.0, green: 0.86, blue: 0.45, alpha: 0.95),
                     x: 0.30 + 0.12 * sin(t * 0.7), y: 0.62 + 0.10 * cos(t * 0.5), radius: short * 0.42).composited(over: image)
        image = blob(CIColor(red: 0.25, green: 0.80, blue: 0.85, alpha: 0.85),
                     x: 0.72 + 0.10 * cos(t * 0.6), y: 0.38 + 0.12 * sin(t * 0.8), radius: short * 0.48).composited(over: image)
        image = blob(CIColor(red: 0.98, green: 0.36, blue: 0.55, alpha: 0.85),
                     x: 0.52 + 0.18 * sin(t * 0.4 + 1), y: 0.50 + 0.16 * cos(t * 0.45 + 2), radius: short * 0.34).composited(over: image)

        // A crisp shape, so sharpness and the distortion effects have something to show.
        let ring = CIFilter.radialGradient()
        ring.center = CGPoint(x: size.width * (0.5 + 0.05 * sin(t)), y: size.height * 0.5)
        ring.radius0 = Float(short * 0.200)
        ring.radius1 = Float(short * 0.204)
        ring.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 0.0)
        ring.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0.9)
        let disc = CIFilter.radialGradient()
        disc.center = ring.center
        disc.radius0 = Float(short * 0.224)
        disc.radius1 = Float(short * 0.228)
        disc.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 1)
        disc.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
        if let ringImage = ring.outputImage, let mask = disc.outputImage {
            let band = CIFilter.blendWithAlphaMask()
            band.inputImage = ringImage.cropped(to: rect)
            band.backgroundImage = CIImage.empty()
            band.maskImage = mask.cropped(to: rect)
            if let output = band.outputImage { image = output.cropped(to: rect).composited(over: image) }
        }
        return image
    }
}
