import CoreGraphics
import CoreImage

/// Zoom.
///
/// There are two ways to zoom, and Booth uses the better one the camera allows.
///
/// An iPhone can zoom with its own lenses, and can switch to its ultra wide lens for a wider picture than
/// its usual one. Booth asks the phone for that (see `BoothLens`), so the picture stays sharp and there is a
/// real zoom out, to 0.5×.
///
/// Any other camera gives one fixed view. There, zooming in means enlarging the middle of the picture until
/// it fills the frame again. That adds no detail: at 2× a shot holds a quarter of the camera's pixels,
/// stretched back to the full size. There is no zooming out, because Booth has no picture beyond the edge of
/// what the camera sends. The enlarging is done on every frame as it arrives, so the preview, photos, strips
/// and videos all show it, and what is saved keeps the size it would have had without zoom.
enum ShotZoom {
    /// The zooms on offer: how far out and in, and the steps shown as buttons.
    struct Scale: Equatable, Sendable {
        let range: ClosedRange<CGFloat>
        /// The steps offered as buttons, and the stops the zoom keys move between.
        let presets: [CGFloat]

        /// From the whole picture to 3×. Past 3 there is too little detail left to be worth saving.
        static let standard = Scale(range: 1...3, presets: [1, 1.5, 2, 3])
        /// For an iPhone with an ultra wide lens: from that lens's whole picture, which is 0.5×.
        static let wide = Scale(range: 0.5...3, presets: [0.5, 1, 2, 3])
    }

    static let range = Scale.standard.range
    static let presets = Scale.standard.presets

    /// `value` kept within the scale and rounded to hundredths. Anything that is not a number is no zoom.
    static func clamped(_ value: CGFloat, in scale: Scale = .standard) -> CGFloat {
        guard value.isFinite else { return 1 }
        let rounded = (value * 100).rounded() / 100
        return min(max(rounded, scale.range.lowerBound), scale.range.upperBound)
    }

    /// Where one press of a zoom key leads from `value`: the next button step in (1) or out (-1).
    static func stepped(_ value: CGFloat, by presses: Int, in scale: Scale = .standard) -> CGFloat {
        var zoom = clamped(value, in: scale)
        for _ in 0..<abs(presses) {
            if presses > 0 {
                zoom = scale.presets.first { $0 > zoom + 0.005 } ?? scale.range.upperBound
            } else {
                zoom = scale.presets.last { $0 < zoom - 0.005 } ?? scale.range.lowerBound
            }
        }
        return zoom
    }

    /// The button step that stands for `value`: the highest one it has reached.
    static func preset(holding value: CGFloat, in scale: Scale = .standard) -> CGFloat {
        let zoom = clamped(value, in: scale)
        return scale.presets.last { $0 <= zoom + 0.005 } ?? scale.range.lowerBound
    }

    /// The zoom as a number with at most one decimal: "1", "1.5", "0.5".
    static func number(_ value: CGFloat) -> String {
        guard value.isFinite else { return "1" }
        let tenths = Int((value * 10).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
    }

    /// The zoom as it is written: "1×", "1.5×".
    static func label(_ value: CGFloat) -> String {
        number(value) + "×"
    }

    // MARK: A camera's own lenses

    /// What an iPhone is asked for at a zoom: which lens, and how far that lens zooms.
    struct LensSetting: Equatable, Sendable {
        var ultraWide: Bool
        /// 1 is the lens's whole picture.
        var factor: CGFloat
    }

    /// The ultra wide lens's whole picture, written as a zoom of the main lens. Apple's number for iPhones.
    static let ultraWideZoom: CGFloat = 0.5

    /// The lens and its zoom for `zoom`. Below 1× only the ultra wide lens has the picture. From 1× up the
    /// main lens is used, because it is the sharper one.
    static func lensSetting(for zoom: CGFloat, hasUltraWide: Bool) -> LensSetting {
        let zoom = clamped(zoom, in: hasUltraWide ? .wide : .standard)
        if zoom < 1 {
            return LensSetting(ultraWide: true, factor: max(1, (zoom / ultraWideZoom * 100).rounded() / 100))
        }
        return LensSetting(ultraWide: false, factor: zoom)
    }

    /// The zoom that a lens setting shows, in the main lens's terms.
    static func zoom(for setting: LensSetting) -> CGFloat {
        setting.ultraWide ? setting.factor * ultraWideZoom : setting.factor
    }

    // MARK: Enlarging

    /// The part of a picture of `size` that stays in view when it is enlarged, in the picture's own coordinates.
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
