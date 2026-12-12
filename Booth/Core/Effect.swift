import CoreImage
import CoreImage.CIFilterBuiltins

/// A look applied to the live preview, and to whatever is captured from it.
///
/// Every effect keeps the image's extent, so the preview, the photo and the video frame all line up.
enum Effect: String, CaseIterable, Identifiable, Sendable {
    case none
    // Color
    case mono, noir, silver, fade, chrome, instant, process, transfer, sepia
    // Stylize
    case comic, thermal, xray, halftone, pixel, bloom, sketch, neon
    // Distort
    case bulge, dent, twirl, squeeze, mirror, kaleidoscope, tunnel

    enum Group: String, CaseIterable, Identifiable {
        case color = "Color"
        case stylize = "Stylize"
        case distort = "Distort"

        var id: String { rawValue }

        var effects: [Effect] { Effect.allCases.filter { $0.group == self } }
    }

    var id: String { rawValue }

    var name: String {
        switch self {
        case .none: "Original"
        case .mono: "Mono"
        case .noir: "Noir"
        case .silver: "Silver"
        case .fade: "Fade"
        case .chrome: "Chrome"
        case .instant: "Instant"
        case .process: "Process"
        case .transfer: "Transfer"
        case .sepia: "Sepia"
        case .comic: "Comic"
        case .thermal: "Thermal"
        case .xray: "X-Ray"
        case .halftone: "Halftone"
        case .pixel: "Pixel"
        case .bloom: "Bloom"
        case .sketch: "Sketch"
        case .neon: "Neon"
        case .bulge: "Bulge"
        case .dent: "Dent"
        case .twirl: "Twirl"
        case .squeeze: "Squeeze"
        case .mirror: "Mirror"
        case .kaleidoscope: "Kaleido"
        case .tunnel: "Tunnel"
        }
    }

    var group: Group {
        switch self {
        case .none, .mono, .noir, .silver, .fade, .chrome, .instant, .process, .transfer, .sepia: .color
        case .comic, .thermal, .xray, .halftone, .pixel, .bloom, .sketch, .neon: .stylize
        case .bulge, .dent, .twirl, .squeeze, .mirror, .kaleidoscope, .tunnel: .distort
        }
    }

    /// Returns `input` with the effect applied, cropped back to the input's extent.
    func apply(to input: CIImage) -> CIImage {
        let extent = input.extent
        guard self != .none, !extent.isEmpty, !extent.isInfinite else { return input }

        let center = CGPoint(x: extent.midX, y: extent.midY)
        let short = Float(min(extent.width, extent.height))
        // Filters that read past the edge get the edge pixels repeated, instead of transparency.
        let clamped = input.clampedToExtent()
        let output: CIImage?

        switch self {
        case .none:
            return input

        case .mono:
            let f = CIFilter.photoEffectMono(); f.inputImage = input; output = f.outputImage
        case .noir:
            let f = CIFilter.photoEffectNoir(); f.inputImage = input; output = f.outputImage
        case .silver:
            let f = CIFilter.photoEffectTonal(); f.inputImage = input; output = f.outputImage
        case .fade:
            let f = CIFilter.photoEffectFade(); f.inputImage = input; output = f.outputImage
        case .chrome:
            let f = CIFilter.photoEffectChrome(); f.inputImage = input; output = f.outputImage
        case .instant:
            let f = CIFilter.photoEffectInstant(); f.inputImage = input; output = f.outputImage
        case .process:
            let f = CIFilter.photoEffectProcess(); f.inputImage = input; output = f.outputImage
        case .transfer:
            let f = CIFilter.photoEffectTransfer(); f.inputImage = input; output = f.outputImage
        case .sepia:
            let f = CIFilter.sepiaTone(); f.inputImage = input; f.intensity = 0.9; output = f.outputImage

        case .comic:
            let f = CIFilter.comicEffect(); f.inputImage = clamped; output = f.outputImage
        case .thermal:
            let f = CIFilter.thermal(); f.inputImage = input; output = f.outputImage
        case .xray:
            let f = CIFilter.xRay(); f.inputImage = input; output = f.outputImage
        case .halftone:
            let f = CIFilter.cmykHalftone()
            f.inputImage = clamped
            f.center = center
            f.width = max(4, short / 110)
            f.sharpness = 0.7
            output = f.outputImage
        case .pixel:
            let f = CIFilter.pixellate()
            f.inputImage = clamped
            f.center = center
            f.scale = max(4, short / 56)
            output = f.outputImage
        case .bloom:
            let f = CIFilter.bloom()
            f.inputImage = clamped
            f.radius = max(4, short / 40)
            f.intensity = 0.9
            output = f.outputImage
        case .sketch:
            let f = CIFilter.lineOverlay()
            f.inputImage = clamped
            f.nrNoiseLevel = 0.07
            f.nrSharpness = 0.71
            f.edgeIntensity = 1
            f.threshold = 0.1
            f.contrast = 50
            // The filter draws dark lines on a clear background, so it needs paper under it.
            let paper = CIImage(color: CIColor(red: 0.98, green: 0.97, blue: 0.95)).cropped(to: extent)
            output = f.outputImage?.composited(over: paper)
        case .neon:
            let edges = CIFilter.edges()
            edges.inputImage = clamped
            edges.intensity = 7
            let glow = CIFilter.bloom()
            glow.inputImage = edges.outputImage
            glow.radius = max(2, short / 120)
            glow.intensity = 1
            output = glow.outputImage

        case .bulge:
            let f = CIFilter.bumpDistortion()
            f.inputImage = clamped
            f.center = center
            f.radius = short * 0.55
            f.scale = 0.55
            output = f.outputImage
        case .dent:
            let f = CIFilter.bumpDistortion()
            f.inputImage = clamped
            f.center = center
            f.radius = short * 0.55
            f.scale = -0.6
            output = f.outputImage
        case .twirl:
            let f = CIFilter.twirlDistortion()
            f.inputImage = clamped
            f.center = center
            f.radius = short * 0.5
            f.angle = 2.2
            output = f.outputImage
        case .squeeze:
            let f = CIFilter.pinchDistortion()
            f.inputImage = clamped
            f.center = center
            f.radius = short * 0.6
            f.scale = 0.6
            output = f.outputImage
        case .mirror:
            // The left half, flipped onto the right half.
            let left = input.cropped(to: CGRect(x: extent.minX, y: extent.minY, width: extent.width / 2, height: extent.height))
            let flip = CGAffineTransform(translationX: extent.minX + extent.maxX, y: 0).scaledBy(x: -1, y: 1)
            output = left.transformed(by: flip).composited(over: input)
        case .kaleidoscope:
            let f = CIFilter.kaleidoscope()
            // Given only the finite picture, the reflections stop short of the corners and leave them clear.
            f.inputImage = clamped
            f.center = center
            f.count = 6
            f.angle = 0
            output = f.outputImage
        case .tunnel:
            let f = CIFilter.lightTunnel()
            f.inputImage = clamped
            f.center = center
            f.rotation = 1.2
            f.radius = short * 0.22
            output = f.outputImage
        }

        return (output ?? input).cropped(to: extent)
    }
}

extension CIImage {
    /// The image flipped left to right, keeping its extent.
    func mirroredHorizontally() -> CIImage {
        let flip = CGAffineTransform(translationX: extent.minX + extent.maxX, y: 0).scaledBy(x: -1, y: 1)
        return transformed(by: flip)
    }

    /// The image moved and scaled so it covers `target`, centered, with the overflow cropped.
    func filling(_ target: CGRect) -> CIImage {
        guard !extent.isEmpty, !extent.isInfinite, !target.isEmpty else { return self }
        let scale = max(target.width / extent.width, target.height / extent.height)
        let scaled = transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let dx = target.minX + (target.width - extent.width * scale) / 2
        let dy = target.minY + (target.height - extent.height * scale) / 2
        return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: target)
    }
}
