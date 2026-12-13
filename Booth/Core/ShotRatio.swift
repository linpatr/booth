import CoreGraphics
import CoreImage
import ImageIO

/// The shape shots are cut to: the camera's whole picture, or a standard shape cut from its middle.
///
/// A camera gives a picture of one shape, 16:9 from an iPhone. Every other shape is a piece of that picture, so
/// it has fewer pixels. The cut is made on each frame as it arrives, so the preview, photos, strips and videos
/// all show the same thing.
enum ShotRatio: String, CaseIterable, Identifiable, Sendable {
    /// The camera's whole picture, whatever its shape.
    case full
    /// 16:9.
    case wide
    /// 4:3.
    case standard
    /// 1:1.
    case square
    /// 4:5, taller than it is wide.
    case upright

    var id: String { rawValue }

    /// The shapes that are cut from the picture, widest first.
    static let standardShapes: [ShotRatio] = [.wide, .standard, .square, .upright]

    /// The two whole numbers the shape is known by, or nil for the camera's own shape.
    var proportions: (width: Int, height: Int)? {
        switch self {
        case .full: nil
        case .wide: (16, 9)
        case .standard: (4, 3)
        case .square: (1, 1)
        case .upright: (4, 5)
        }
    }

    /// Width over height, or nil for the camera's own shape.
    var value: CGFloat? {
        proportions.map { CGFloat($0.width) / CGFloat($0.height) }
    }

    /// The shape as it is written, such as "4:3", or nil for the camera's own shape.
    var numbers: String? {
        proportions.map { "\($0.width):\($0.height)" }
    }

    /// A word for the shape, shown next to its numbers.
    var word: String {
        switch self {
        case .full: "Whole Picture"
        case .wide: "Wide"
        case .standard: "Standard"
        case .square: "Square"
        case .upright: "Upright"
        }
    }

    // MARK: The cut

    /// The largest piece of this shape in the middle of a picture of `size`, in whole pixels.
    ///
    /// The side that is cut comes out as an even number, because video encoders need that. A shape the picture
    /// already has, to within two pixels, gives back the whole picture.
    func cropRect(in size: CGSize) -> CGRect {
        let whole = CGRect(origin: .zero, size: size)
        guard let value, size.width >= 2, size.height >= 2 else { return whole }
        var width = size.width
        var height = size.height
        if value < size.width / size.height {
            width = Self.evenLength(size.height * value, atMost: size.width)
        } else {
            height = Self.evenLength(size.width / value, atMost: size.height)
        }
        if size.width - width <= 2, size.height - height <= 2 { return whole }
        return CGRect(
            x: ((size.width - width) / 2).rounded(.down),
            y: ((size.height - height) / 2).rounded(.down),
            width: width,
            height: height
        )
    }

    private static func evenLength(_ length: CGFloat, atMost limit: CGFloat) -> CGFloat {
        let nearest = (length / 2).rounded() * 2
        let largest = (limit / 2).rounded(.down) * 2
        return max(2, min(nearest, largest))
    }

    /// Whether this shape takes anything off a picture of `size`. Before the size is known, a standard shape
    /// is taken to cut.
    func cuts(_ size: CGSize) -> Bool {
        guard size.width >= 2, size.height >= 2 else { return self != .full }
        return cropRect(in: size).size != size
    }

    // MARK: What to offer

    /// The shapes to offer for a camera whose whole picture has `size`: the whole picture first, then each
    /// standard shape that would cut something off. A 16:9 camera is not offered 16:9 twice.
    static func choices(for size: CGSize) -> [ShotRatio] {
        [.full] + standardShapes.filter { $0.cuts(size) }
    }

    /// What this choice comes to on a picture of `size`: a shape the picture already has is the whole picture.
    func resolved(for size: CGSize) -> ShotRatio {
        cuts(size) ? self : .full
    }

    /// The numbers of the well-known shape a picture of `size` has, such as "16:9", or nil if it has none.
    static func numbers(of size: CGSize) -> String? {
        guard size.width >= 2, size.height >= 2 else { return nil }
        let shape = size.width / size.height
        let known = [(16, 9), (3, 2), (4, 3), (5, 4), (1, 1), (4, 5), (3, 4), (2, 3), (9, 16)]
        for (width, height) in known {
            let value = CGFloat(width) / CGFloat(height)
            if abs(shape - value) <= value * 0.01 { return "\(width):\(height)" }
        }
        return nil
    }

    /// What the button shows: "4:3", or for the whole picture the camera's own numbers, or "Full" if its shape
    /// has no well-known numbers.
    func shortTitle(for size: CGSize) -> String {
        numbers ?? Self.numbers(of: size) ?? "Full"
    }

    /// The line in a menu: "4:3   Standard", or "16:9   Whole Picture" for the camera's own shape.
    func menuTitle(for size: CGSize) -> String {
        [numbers ?? Self.numbers(of: size), word].compactMap { $0 }.joined(separator: "   ")
    }

    // MARK: Metadata

    /// Photo metadata with the sizes it records changed to `size`, for a picture that has been cut.
    static func properties(_ properties: [String: Any], resizedTo size: CGSize) -> [String: Any] {
        var result = properties
        let width = Int(size.width)
        let height = Int(size.height)
        if result[kCGImagePropertyPixelWidth as String] != nil { result[kCGImagePropertyPixelWidth as String] = width }
        if result[kCGImagePropertyPixelHeight as String] != nil { result[kCGImagePropertyPixelHeight as String] = height }
        if var exif = result[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            if exif[kCGImagePropertyExifPixelXDimension as String] != nil { exif[kCGImagePropertyExifPixelXDimension as String] = width }
            if exif[kCGImagePropertyExifPixelYDimension as String] != nil { exif[kCGImagePropertyExifPixelYDimension as String] = height }
            result[kCGImagePropertyExifDictionary as String] = exif
        }
        return result
    }
}

extension CIImage {
    /// The middle of the image cut to `ratio`, with its corner moved back to zero.
    /// The whole picture comes back as it is.
    func cut(to ratio: ShotRatio) -> CIImage {
        guard !extent.isEmpty, !extent.isInfinite else { return self }
        let piece = ratio.cropRect(in: extent.size)
        guard piece.size != extent.size else { return self }
        let target = piece.offsetBy(dx: extent.minX, dy: extent.minY)
        return cropped(to: target).transformed(by: CGAffineTransform(translationX: -target.minX, y: -target.minY))
    }
}
