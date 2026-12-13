import CoreGraphics
import CoreImage

/// Booth's own zoom.
///
/// macOS publishes no way for a Mac app to move an iPhone's lens (the system keeps its own framing controls in
/// Control Center's video menu). So zooming in here means enlarging the middle of the picture until it fills
/// the frame again. That adds no detail: at 2× a shot holds a quarter of the camera's pixels, stretched back to
/// the full size. There is no zooming out, because Booth has no picture beyond the edge of what the camera sends.
///
/// The enlarging is done on every frame as it arrives, so the preview, photos, strips and videos all show it,
/// and what is saved keeps the size it would have had without zoom.
enum ShotZoom {
    /// 1 is the whole picture. Past 3 there is too little detail left to be worth saving.
    static let range: ClosedRange<CGFloat> = 1...3

    /// The steps offered as buttons, and the stops the zoom keys move between.
    static let presets: [CGFloat] = [1, 1.5, 2, 3]

    /// `value` kept within the range and rounded to hundredths. Anything that is not a number is no zoom.
    static func clamped(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return range.lowerBound }
        let rounded = (value * 100).rounded() / 100
        return min(max(rounded, range.lowerBound), range.upperBound)
    }

    /// Where one press of a zoom key leads from `value`: the next button step in (1) or out (-1).
    static func stepped(_ value: CGFloat, by presses: Int) -> CGFloat {
        var zoom = clamped(value)
        for _ in 0..<abs(presses) {
            if presses > 0 {
                zoom = presets.first { $0 > zoom + 0.005 } ?? range.upperBound
            } else {
                zoom = presets.last { $0 < zoom - 0.005 } ?? range.lowerBound
            }
        }
        return zoom
    }

    /// The button step that stands for `value`: the highest one it has reached.
    static func preset(holding value: CGFloat) -> CGFloat {
        let zoom = clamped(value)
        return presets.last { $0 <= zoom + 0.005 } ?? range.lowerBound
    }

    /// The zoom as a number with at most one decimal: "1", "1.5", "2.3".
    static func number(_ value: CGFloat) -> String {
        let tenths = Int((clamped(value) * 10).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
    }

    /// The zoom as it is written: "1×", "1.5×".
    static func label(_ value: CGFloat) -> String {
        number(value) + "×"
    }

    /// The part of a picture of `size` that stays in view, in the picture's own coordinates.
    static func visibleRect(in size: CGSize, zoom: CGFloat) -> CGRect {
        let zoom = clamped(zoom)
        let width = size.width / zoom
        let height = size.height / zoom
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }
}

extension CIImage {
    /// The middle of the image enlarged `zoom` times, filling the image's own extent.
    /// A zoom of 1 gives the image back as it is.
    func zoomed(by zoom: CGFloat) -> CIImage {
        let zoom = ShotZoom.clamped(zoom)
        guard zoom > 1, !extent.isEmpty, !extent.isInfinite else { return self }
        let extent = extent
        // Enlarge about the origin, then slide the picture so its middle is back where it was.
        // The edge pixels are repeated outward first, so the enlarging never mixes in empty space.
        let enlarged = clampedToExtent().applyingFilter("CIBicubicScaleTransform", parameters: [
            kCIInputScaleKey: zoom,
            kCIInputAspectRatioKey: 1,
            "inputB": 0,
            "inputC": 0.75,
        ])
        let slide = CGAffineTransform(translationX: extent.midX * (1 - zoom), y: extent.midY * (1 - zoom))
        return enlarged.transformed(by: slide).cropped(to: extent)
    }
}
