import CoreGraphics

/// How the grid of all shots is laid out: rows that each fill the width, every shot keeping its own shape.
///
/// Booth's shots are not one shape. A photo is wide, a 1 × 4 strip is tall and narrow, a 4 × 1 strip is a long
/// band. Square tiles would crop most of a strip away. So each row is filled the way Photos fills its rows:
/// shots are added until the row is about the wanted height, then the row is scaled to fit the width exactly.
enum ShotGridLayout {
    struct Row: Equatable {
        /// Which shots are in the row, as places in the list of shots.
        let range: Range<Int>
        let height: CGFloat
        /// The width of each shot in the row, in order.
        let widths: [CGFloat]

        /// How far the middle of a shot is from the row's leading edge.
        func centerX(of index: Int, spacing: CGFloat) -> CGFloat {
            let place = index - range.lowerBound
            let before = widths[..<place].reduce(0, +) + CGFloat(place) * spacing
            return before + widths[place] / 2
        }
    }

    /// A shot with no known shape yet is drawn as a wide photo.
    static let unknownAspectRatio: CGFloat = 16.0 / 9.0

    /// Shapes beyond these are drawn cropped to them, so one extreme shot cannot take a whole row or vanish.
    /// The lower limit lets the tallest strip through whole: a column of four 4:5 shots is 0.21.
    static let aspectRatioLimits: ClosedRange<CGFloat> = 0.2...3.6

    /// The shape a shot is drawn in: its own, within the limits.
    static func drawnAspectRatio(_ aspectRatio: CGFloat?) -> CGFloat {
        guard let aspectRatio, aspectRatio.isFinite, aspectRatio > 0 else { return unknownAspectRatio }
        return min(max(aspectRatio, aspectRatioLimits.lowerBound), aspectRatioLimits.upperBound)
    }

    /// Splits the shots into rows for a grid `width` wide.
    ///
    /// Every row but the last fills the width exactly, at a height near `targetHeight`. The last row keeps the
    /// target height and stops short of the trailing edge: stretched to fit, a single leftover shot would be huge.
    static func rows(aspectRatios: [CGFloat?], width: CGFloat, targetHeight: CGFloat, spacing: CGFloat) -> [Row] {
        guard width > 0, targetHeight > 0, !aspectRatios.isEmpty else { return [] }
        let aspects = aspectRatios.map(drawnAspectRatio)

        /// The height at which `count` shots, whose shapes add up to `sum`, fill the width.
        func fillingHeight(count: Int, sum: CGFloat) -> CGFloat {
            max(width - spacing * CGFloat(count - 1), 1) / sum
        }

        var rows: [Row] = []
        var start = 0
        var sum: CGFloat = 0
        for (index, aspect) in aspects.enumerated() {
            let count = index - start
            if count > 0 {
                let without = fillingHeight(count: count, sum: sum)
                let with = fillingHeight(count: count + 1, sum: sum + aspect)
                // One more shot would make the row shorter than wanted. The row ends here if that would
                // leave it further from the wanted height than it is now.
                if with < targetHeight, abs(without - targetHeight) <= targetHeight - with {
                    rows.append(row(aspects, start..<index, height: without, width: width, spacing: spacing, fills: true))
                    start = index
                    sum = 0
                }
            }
            sum += aspect
        }

        let count = aspects.count - start
        let filling = fillingHeight(count: count, sum: sum)
        // Too many shots for the target height still have to fit, so then the last row fills the width too.
        let fills = filling <= targetHeight
        rows.append(row(aspects, start..<aspects.count, height: fills ? filling : targetHeight, width: width, spacing: spacing, fills: fills))
        return rows
    }

    /// Sizes are whole points, so pictures are not drawn across pixel edges. In a row that fills the width,
    /// the last shot takes up what the rounding left over.
    private static func row(_ aspects: [CGFloat], _ range: Range<Int>, height: CGFloat, width: CGFloat, spacing: CGFloat, fills: Bool) -> Row {
        var widths = aspects[range].map { max(($0 * height).rounded(), 1) }
        if fills, let last = widths.indices.last {
            let others = widths[..<last].reduce(0, +) + spacing * CGFloat(widths.count - 1)
            widths[last] = max(width - others, 1)
        }
        return Row(range: range, height: max(height.rounded(), 1), widths: widths)
    }

    /// The shot the up or down arrow moves to: in the row `rowOffset` rows away, the one whose middle is
    /// nearest to the middle of the shot at `index`. Nil at the first and last rows, where there is nowhere to go.
    static func index(from index: Int, movingRows rowOffset: Int, in rows: [Row], spacing: CGFloat) -> Int? {
        guard let current = rows.firstIndex(where: { $0.range.contains(index) }) else { return nil }
        let target = current + rowOffset
        guard target != current, rows.indices.contains(target) else { return nil }
        let center = rows[current].centerX(of: index, spacing: spacing)
        return rows[target].range.min { first, second in
            abs(rows[target].centerX(of: first, spacing: spacing) - center) < abs(rows[target].centerX(of: second, spacing: spacing) - center)
        }
    }

    /// The height, in pixels, to ask for a shot's picture at, for a tile `tileHeight` points tall.
    ///
    /// Heights come in a few steps. Dragging the size slider then reuses the pictures already made, and makes
    /// new ones only when a step is crossed.
    static func thumbnailPixelHeight(tileHeight: CGFloat, scale: CGFloat) -> CGFloat {
        let needed = tileHeight * max(scale, 1)
        return thumbnailPixelHeights.first { $0 >= needed } ?? thumbnailPixelHeights[thumbnailPixelHeights.count - 1]
    }

    static let thumbnailPixelHeights: [CGFloat] = [192, 288, 432, 648, 960]
}
