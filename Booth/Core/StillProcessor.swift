import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// How four shots are laid out on one sheet.
enum StripLayout: String, CaseIterable, Identifiable, Sendable {
    /// One column of four, the classic photo booth strip.
    case strip
    /// One row of four.
    case row
    /// Two by two.
    case grid

    var id: String { rawValue }

    var name: String {
        switch self {
        case .strip: "Column"
        case .row: "Row"
        case .grid: "Grid"
        }
    }

    /// Columns by rows, the way the layout is written next to its name.
    var dimensions: String { "\(columns) × \(rows)" }

    var columns: Int {
        switch self {
        case .strip: 1
        case .row: 4
        case .grid: 2
        }
    }

    var rows: Int { 4 / columns }
}

/// Turns captured pixels into finished files. No camera or UI state, so it can run off the main thread.
enum StillProcessor {
    static let workingSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    /// Decodes a captured photo, upright, then cuts it to the shape, zooms it, mirrors it and applies the
    /// effect as the preview did.
    static func image(fromPhotoData data: Data, mirrored: Bool, effect: Effect, ratio: ShotRatio = .full, zoom: CGFloat = 1) -> CIImage? {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return nil }
        return finish(image, properties: uprightProperties(image.properties), mirrored: mirrored, effect: effect, ratio: ratio, zoom: zoom)
    }

    /// A camera still used in place of the live frame, and what became of it.
    struct MatchedStill {
        /// The finished shot, or nil if the live frame should be used.
        var image: CIImage?
        /// The size of the part used, before the shape is cut. Nil if none was used.
        var whole: CGSize?
        /// False if the still was compared with the live picture and showed something else.
        var matched: Bool?
        /// What happened, for the log.
        var note: String
    }

    /// Decodes the camera's own still and cuts it to the part that shows what `reference`, the camera's whole
    /// live picture at the press, showed (see `StillMatch`). Then it is finished as the preview was. The image is
    /// nil if the still could not be read or shows something else: then the live frame is the shot.
    ///
    /// The part is used even when it is no larger than the live picture, as when the camera zoomed: a photo is
    /// cleaner than a frame of compressed video. And it is never enlarged. A camera that zoomed its still by
    /// enlarging the middle (`lensZoom` past 1) has its part shrunk back to the detail it holds.
    static func matchedImage(fromPhotoData data: Data, reference: CIImage, lensZoom: CGFloat, mirrored: Bool,
                             effect: Effect, ratio: ShotRatio, zoom: CGFloat, context: CIContext) -> MatchedStill {
        guard var still = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            return MatchedStill(image: nil, note: "the still could not be read")
        }
        let metadata = uprightProperties(still.properties)
        still = still.transformed(by: CGAffineTransform(translationX: -still.extent.minX, y: -still.extent.minY))
        let stillSize = "\(Int(still.extent.width))x\(Int(still.extent.height))"
        guard let match = StillMatch.find(in: still, reference: reference, lensZoom: lensZoom, context: context) else {
            return MatchedStill(image: nil, note: "still \(stillSize) could not be compared")
        }
        let rect = match.rect.integral.intersection(still.extent)
        let found = "still \(stillSize), live picture found at \(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height)), score \(String(format: "%.2f", match.score))"
        guard match.score >= StillMatch.minimumScore else {
            return MatchedStill(image: nil, matched: false, note: "\(found): too unlike the live picture")
        }
        var piece = still.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        // A still squeezed to another height than the video is brought back to the live picture's shape.
        let aspect = reference.extent.width / reference.extent.height
        var size = rect.size
        var note = found
        if abs(rect.width / rect.height - aspect) / aspect > 0.005 {
            size = CGSize(width: rect.width, height: (rect.width / aspect).rounded())
            piece = piece
                .transformed(by: CGAffineTransform(scaleX: 1, y: size.height / rect.height))
                .cropped(to: CGRect(origin: .zero, size: size))
            note += ", height changed to \(Int(size.height))"
        }
        // A part nearly the whole still, when the camera's video was zoomed, means the camera zoomed the still
        // too, by enlarging its middle. Its real detail is the zoom smaller.
        if lensZoom > 1.05, rect.width > still.extent.width / lensZoom.squareRoot() {
            let scale = 1 / lensZoom
            let detail = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
            piece = piece
                .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: detail.height / size.height,
                                                                        kCIInputAspectRatioKey: (detail.width / size.width) / (detail.height / size.height)])
                .cropped(to: CGRect(origin: .zero, size: detail))
            size = detail
            note += ", enlarged by the camera, shrunk to its detail, \(Int(size.width))x\(Int(size.height))"
        }
        let properties = ShotRatio.properties(metadata, resizedTo: size)
        let image = finish(piece, properties: properties, mirrored: mirrored, effect: effect, ratio: ratio, zoom: zoom)
        return MatchedStill(image: image, whole: size, matched: true, note: note)
    }

    /// Cuts an upright still to the shape, zooms it, mirrors it and applies the effect as the preview did.
    private static func finish(_ image: CIImage, properties: [String: Any], mirrored: Bool, effect: Effect,
                               ratio: ShotRatio, zoom: CGFloat) -> CIImage {
        var image = image
        var properties = properties
        let whole = image.extent.size
        image = image.cut(to: ratio)
        if image.extent.size != whole { properties = ShotRatio.properties(properties, resizedTo: image.extent.size) }
        image = image.zoomed(by: zoom)
        if mirrored { image = image.mirroredHorizontally() }
        image = effect.apply(to: image)
        // Start the extent at zero so later crops and renders can use plain sizes.
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        return image.settingProperties(properties)
    }

    /// Metadata with the rotation cleared, because the pixels have already been turned upright.
    static func uprightProperties(_ properties: [String: Any]) -> [String: Any] {
        var result = properties
        result[kCGImagePropertyOrientation as String] = 1
        if var tiff = result[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            result[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        return result
    }

    /// HEIC data for `image`, falling back to JPEG if the HEIC encoder is not available. `note` goes in its metadata.
    static func encode(_ image: CIImage, context: CIContext, quality: Double = 0.9, note: ShotNote? = nil) -> (data: Data, fileExtension: String)? {
        let image = note == nil ? image : image.settingProperties(ShotNote.properties(image.properties, adding: note))
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality
        ]
        if let data = context.heifRepresentation(of: image, format: .RGBA8, colorSpace: workingSpace, options: options) {
            return (data, "heic")
        }
        if let data = context.jpegRepresentation(of: image, colorSpace: workingSpace, options: options) {
            return (data, "jpg")
        }
        return nil
    }

    /// HEIC data for a bitmap, used for the composed strip. `note` goes in its metadata.
    static func encode(_ image: CGImage, quality: Double = 0.9, note: ShotNote? = nil) -> (data: Data, fileExtension: String)? {
        var properties = ShotNote.properties([:], adding: note)
        properties[kCGImageDestinationLossyCompressionQuality as String] = quality
        for (type, ext) in [(UTType.heic, "heic"), (UTType.jpeg, "jpg")] {
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            if CGImageDestinationFinalize(destination) { return (data as Data, ext) }
        }
        return nil
    }

    // MARK: Strip

    /// The size of the finished sheet for shots of the given aspect ratio (width over height).
    static func sheetSize(layout: StripLayout, shotAspect: CGFloat) -> CGSize {
        let metrics = SheetMetrics(layout: layout, shotAspect: shotAspect)
        return metrics.sheetSize
    }

    /// Draws up to four shots on a paper-white sheet with the date under them.
    static func composeSheet(_ shots: [CGImage], layout: StripLayout, date: Date) -> CGImage? {
        guard let first = shots.first else { return nil }
        let aspect = CGFloat(first.width) / CGFloat(max(first.height, 1))
        let metrics = SheetMetrics(layout: layout, shotAspect: aspect)
        let size = metrics.sheetSize

        guard let context = CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: workingSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // Paper.
        context.setFillColor(CGColor(red: 0.985, green: 0.98, blue: 0.965, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high

        for (index, shot) in shots.prefix(4).enumerated() {
            let cell = metrics.cellRect(index: index)
            context.saveGState()
            context.addPath(CGPath(roundedRect: cell, cornerWidth: metrics.cornerRadius, cornerHeight: metrics.cornerRadius, transform: nil))
            context.clip()
            context.draw(shot, in: aspectFillRect(for: CGSize(width: shot.width, height: shot.height), in: cell))
            context.restoreGState()
        }

        // The date, centered in the footer.
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        let caption = NSAttributedString(
            string: formatter.string(from: date).uppercased(),
            attributes: [
                .font: NSFont.systemFont(ofSize: metrics.captionSize, weight: .medium),
                .foregroundColor: NSColor(white: 0.32, alpha: 1),
                .kern: metrics.captionSize * 0.18,
            ]
        )
        let line = CTLineCreateWithAttributedString(caption)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        context.textPosition = CGPoint(
            x: (size.width - bounds.width) / 2 - bounds.minX,
            y: (metrics.footer - bounds.height) / 2 - bounds.minY + metrics.margin * 0.35
        )
        CTLineDraw(line, context)

        return context.makeImage()
    }

    static func aspectFillRect(for imageSize: CGSize, in rect: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return rect }
        let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
    }
}

/// The measurements of a sheet, in pixels, with the origin at the bottom left as Core Graphics draws.
struct SheetMetrics {
    let layout: StripLayout
    let cellSize: CGSize
    let margin: CGFloat = 56
    let gap: CGFloat = 36
    let footer: CGFloat = 150
    let cornerRadius: CGFloat = 14
    let captionSize: CGFloat = 34

    init(layout: StripLayout, shotAspect: CGFloat) {
        self.layout = layout
        let aspect = shotAspect.isFinite && shotAspect > 0.2 ? shotAspect : 4.0 / 3.0
        let width: CGFloat = 1200
        cellSize = CGSize(width: width, height: (width / aspect).rounded())
    }

    var rows: Int { layout.rows }

    var sheetSize: CGSize {
        let columns = CGFloat(layout.columns)
        let rows = CGFloat(rows)
        return CGSize(
            width: margin * 2 + cellSize.width * columns + gap * (columns - 1),
            height: margin + cellSize.height * rows + gap * (rows - 1) + footer
        )
    }

    /// Shots read left to right, top to bottom.
    func cellRect(index: Int) -> CGRect {
        let column = CGFloat(index % layout.columns)
        let row = CGFloat(index / layout.columns)
        let top = sheetSize.height - margin - row * (cellSize.height + gap)
        return CGRect(
            x: margin + column * (cellSize.width + gap),
            y: top - cellSize.height,
            width: cellSize.width,
            height: cellSize.height
        )
    }
}

/// Names for files Booth writes, such as "Booth 2026-12-12 at 14.03.22.heic".
enum ShotName {
    static func make(date: Date = Date(), fileExtension: String, suffix: String? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let tail = suffix.map { " \($0)" } ?? ""
        return "Booth \(formatter.string(from: date))\(tail).\(fileExtension)"
    }

    /// A URL in `folder` for `name` that does not collide with a file already there.
    static func uniqueURL(in folder: URL, name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(counter).\(ext)")
            counter += 1
        }
        return candidate
    }
}
