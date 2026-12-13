import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Puts a shot on a pasteboard so that Copy works wherever it is pasted.
///
/// A photo goes on as one item in two forms: its file, for apps that take files (Finder, Messages, Mail),
/// and the picture itself as PNG, for apps that only take pictures (an image editor, a new picture from the
/// clipboard). Finder does the same with a copied file, so apps that take files already pick the file.
/// A video goes on as its file only.
enum ShotClipboard {
    /// The picture in a file as PNG, turned upright. Nil when the file is not a picture.
    static func pngData(ofImageAt url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        // Asking for a "thumbnail" at full size is how ImageIO applies the rotation stored in the file.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Replaces what is on the pasteboard with the file, and with the picture too when there is one.
    @discardableResult
    static func write(fileAt url: URL, png: Data?, to pasteboard: NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        if let png { item.setData(png, forType: .png) }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }
}
