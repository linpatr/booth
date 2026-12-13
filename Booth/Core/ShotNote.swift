import Foundation
import ImageIO

/// How a shot was taken, kept in its file's EXIF user comment, so the viewer can say it later, also for shots that
/// went to Photos: "Booth | Full-size photo | Main 1× | Portrait f/3". The words after the source are the size
/// label's lens and effects at the moment the shot was taken.
struct ShotNote: Equatable {
    enum Source: String {
        /// The camera's own full-size photo, cut to the part the preview showed.
        case fullSize = "Full-size photo"
        /// A frame of the live video.
        case videoFrame = "Video frame"
        /// Frames of the live video on a strip sheet.
        case videoFrames = "Video frames"
    }

    var source: Source
    var settings: [String] = []

    private static let mark = "Booth"
    private static let separator = " | "

    /// The note as stored. An EXIF comment is plain ASCII, so a zoom's "×" is written as "x".
    var comment: String {
        ([Self.mark, source.rawValue] + settings).joined(separator: Self.separator).replacingOccurrences(of: "×", with: "x")
    }

    init(source: Source, settings: [String] = []) {
        self.source = source
        self.settings = settings
    }

    init?(comment: String) {
        let parts = comment.components(separatedBy: Self.separator)
        guard parts.count >= 2, parts[0] == Self.mark, let source = Source(rawValue: parts[1]) else { return nil }
        self.source = source
        // "Main 2x" was written for "Main 2×".
        settings = parts.dropFirst(2).map { item in
            guard item.hasSuffix("x"), item.dropLast().last?.isNumber == true else { return item }
            return item.dropLast() + "×"
        }
    }

    /// `properties` with the note as the EXIF user comment, keeping everything else.
    static func properties(_ properties: [String: Any], adding note: ShotNote?) -> [String: Any] {
        guard let note else { return properties }
        var result = properties
        var exif = result[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        exif[kCGImagePropertyExifUserComment as String] = note.comment
        result[kCGImagePropertyExifDictionary as String] = exif
        return result
    }

    /// The note in an image file's properties, as read with Image I/O, if Booth wrote one.
    static func read(from properties: [String: Any]) -> ShotNote? {
        guard let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let comment = exif[kCGImagePropertyExifUserComment as String] as? String else { return nil }
        return ShotNote(comment: comment)
    }
}

/// What the viewer's label says about a saved shot: its size, and how it was taken when its file says.
struct ShotDetails: Equatable {
    var isVideo = false
    /// The shot's pixels, upright.
    var pixels: CGSize
    var note: ShotNote?

    var title: String {
        if isVideo { return "Video \(ShotSizes.pixels(pixels))" }
        let size = ShotSizes.megapixels(pixels)
        return note?.source == .videoFrames ? "Strip \(size)" : "Photo \(size)"
    }

    /// The short words after the size: where the picture came from.
    var sourceText: String? { isVideo ? nil : note?.source.rawValue }

    var help: String {
        var lines = ["\(Int(pixels.width)) × \(Int(pixels.height)) pixels."]
        guard !isVideo else { return lines[0] }
        switch note?.source {
        case .fullSize: lines.append("The camera's own full-size photo, cut to the part the preview showed.")
        case .videoFrame: lines.append("A frame of the live video.")
        case .videoFrames: lines.append("Frames of the live video, on one sheet.")
        case nil: lines.append("Booth did not note how this one was taken.")
        }
        if let settings = note?.settings, !settings.isEmpty {
            lines.append("Taken with \(ShotSizes.list(settings)).")
        }
        return lines.joined(separator: "\n")
    }
}
