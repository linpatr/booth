import CoreImage

/// Finds the part of a camera's own still that shows what the live picture showed.
///
/// An iPhone's full-size photo can be framed differently from the video Booth shows: a 4:3 picture where the
/// video is 16:9, without the zoom the phone puts on its video, or a little wider than video that is trimmed to
/// keep it steady, or squeezed to a different height. So the still is compared with the live frame, both made
/// small and grey, at many sizes and positions: first roughly, over a wide range, then finely around the best,
/// then at slightly different heights. If even the best part is not close, the still shows something else
/// (another lens, say), and it is not used.
enum StillMatch {
    struct Match: Equatable {
        /// The part of the still, in the still's own coordinates.
        var rect: CGRect
        /// How alike the two pictures are, from -1 to 1. 1 is the same picture, whatever the brightness and contrast.
        var score: Double
    }

    /// Below this the still is taken to show something other than the live picture.
    static let minimumScore = 0.75

    /// The part of `still` most like `reference`, the live picture. `lensZoom` is how far the camera zoomed its
    /// video, in case the still was taken without that zoom. Nil if either picture could not be read.
    static func find(in still: CIImage, reference: CIImage, lensZoom: CGFloat = 1, context: CIContext) -> Match? {
        let frame = reference.extent
        let whole = still.extent
        guard !frame.isEmpty, !frame.isInfinite, !whole.isEmpty, !whole.isInfinite else { return nil }
        let topFirst = rendersTopRowFirst(context: context)
        let aspect = frame.width / frame.height
        // Positions and sizes below are fractions of the still, measured from its top left.
        let base = CGRect.centred(aspect: aspect * whole.height / whole.width, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

        func target(width: Int) -> Target? {
            let height = max(4, Int((CGFloat(width) / aspect).rounded()))
            return grey(reference, width: width, height: height, topFirst: topFirst, context: context).map(Target.init)
        }
        /// The still, small enough that a part `fraction` of its width wide has a little more than `width` pixels.
        func picture(forPartsOf fraction: CGFloat, width: Int) -> Grey? {
            let pixels = max(8, Int((1.25 * CGFloat(width) / fraction).rounded()))
            let rows = max(8, Int((CGFloat(pixels) * whole.height / whole.width).rounded()))
            return grey(still, width: pixels, height: rows, topFirst: topFirst, context: context)
        }

        // Roughly: every size, each at positions up to 8% from the middle, in steps of 1%.
        guard let rough = target(width: 32) else { return nil }
        var zooms: [CGFloat] = [1]
        if lensZoom > 1.05 { zooms.append(lensZoom) }
        var best: (rect: CGRect, score: Double)?
        for zoom in zooms {
            guard let small = picture(forPartsOf: base.width / zoom, width: rough.width) else { continue }
            for trim in [1, 0.95, 0.9, 0.85, 0.8] as [CGFloat] {
                let size = CGSize(width: base.width * trim / zoom, height: base.height * trim / zoom)
                let middle = CGRect(x: 0.5 - size.width / 2, y: 0.5 - size.height / 2, width: size.width, height: size.height)
                let stepsX = Int((min(0.08, (1 - size.width) / 2) / 0.01).rounded(.down))
                let stepsY = Int((min(0.08, (1 - size.height) / 2) / 0.01).rounded(.down))
                for dx in -stepsX...stepsX {
                    for dy in -stepsY...stepsY {
                        let rect = middle.offsetBy(dx: CGFloat(dx) * 0.01, dy: CGFloat(dy) * 0.01)
                        let score = rough.score(of: rect, in: small)
                        if score > (best?.score ?? -2) { best = (rect, score) }
                    }
                }
            }
        }
        guard let roughBest = best?.rect, let sharp = target(width: 96),
              let large = picture(forPartsOf: roughBest.width, width: sharp.width) else { return nil }

        // Finely: sizes within 3% of the rough one, at positions up to 2% from it, in steps of 0.4%.
        best = nil
        for factor in [0.97, 0.985, 1, 1.015, 1.03] as [CGFloat] {
            let sized = roughBest.scaled(by: factor)
            for dx in -5...5 {
                for dy in -5...5 {
                    guard let rect = sized.offsetBy(dx: CGFloat(dx) * 0.004, dy: CGFloat(dy) * 0.004).moved(inside: unit) else { continue }
                    let score = sharp.score(of: rect, in: large)
                    if score > (best?.score ?? -2) { best = (rect, score) }
                }
            }
        }
        // Then the height alone, in case the still is squeezed differently from the video.
        if let placed = best?.rect {
            for stretch in [0.92, 0.94, 0.96, 0.98, 1.02, 1.04, 1.06, 1.08] as [CGFloat] {
                let height = placed.height * stretch
                for dy in -3...3 {
                    let candidate = CGRect(x: placed.minX, y: placed.midY - height / 2 + CGFloat(dy) * 0.004,
                                           width: placed.width, height: height)
                    guard let rect = candidate.moved(inside: unit) else { continue }
                    let score = sharp.score(of: rect, in: large)
                    if score > (best?.score ?? -2) { best = (rect, score) }
                }
            }
        }
        guard let found = best else { return nil }
        let rect = CGRect(x: whole.minX + found.rect.minX * whole.width,
                          y: whole.minY + (1 - found.rect.maxY) * whole.height,
                          width: found.rect.width * whole.width,
                          height: found.rect.height * whole.height)
        return Match(rect: rect, score: found.score)
    }

    // MARK: Pictures in grey

    /// A picture's grey levels, from 0 to 1, row by row from the top.
    struct Grey {
        let width: Int
        let height: Int
        let levels: [Float]

        /// The level at a point in pixels from the top left, blended from the four nearest pixels.
        func level(x: Float, y: Float) -> Float {
            let fx = min(max(x, 0), Float(width - 1))
            let fy = min(max(y, 0), Float(height - 1))
            let x0 = Int(fx), y0 = Int(fy)
            let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
            let ax = fx - Float(x0), ay = fy - Float(y0)
            let top = levels[y0 * width + x0] * (1 - ax) + levels[y0 * width + x1] * ax
            let bottom = levels[y1 * width + x0] * (1 - ax) + levels[y1 * width + x1] * ax
            return top * (1 - ay) + bottom * ay
        }
    }

    /// The live picture, ready to be compared with parts of the still.
    struct Target {
        let width: Int
        let height: Int
        /// Each level less the average level.
        let centred: [Float]
        /// The square root of the sum of the squares of `centred`.
        let spread: Float

        init(_ grey: Grey) {
            width = grey.width
            height = grey.height
            let mean = grey.levels.reduce(0, +) / Float(max(grey.levels.count, 1))
            centred = grey.levels.map { $0 - mean }
            spread = centred.reduce(0) { $0 + $1 * $1 }.squareRoot()
        }

        /// How alike this picture is to the part `rect` (fractions of `picture`, from its top left) of `picture`:
        /// their correlation, from -1 to 1. 0 if either is flat.
        func score(of rect: CGRect, in picture: Grey) -> Double {
            guard spread > 1e-6 else { return 0 }
            let pictureWidth = Float(picture.width), pictureHeight = Float(picture.height)
            let left = Float(rect.minX), top = Float(rect.minY)
            let stepX = Float(rect.width) / Float(width), stepY = Float(rect.height) / Float(height)
            var shared: Float = 0, sum: Float = 0, squares: Float = 0
            for row in 0..<height {
                let y = (top + stepY * (Float(row) + 0.5)) * pictureHeight - 0.5
                for column in 0..<width {
                    let x = (left + stepX * (Float(column) + 0.5)) * pictureWidth - 0.5
                    let level = picture.level(x: x, y: y)
                    shared += centred[row * width + column] * level
                    sum += level
                    squares += level * level
                }
            }
            let variation = squares - sum * sum / Float(width * height)
            guard variation > 1e-9 else { return 0 }
            return Double(shared / (spread * variation.squareRoot()))
        }
    }

    /// The grey levels of `image` scaled to `width` by `height`, rows from the top.
    static func grey(_ image: CIImage, width: Int, height: Int, topFirst: Bool, context: CIContext) -> Grey? {
        let extent = image.extent
        guard !extent.isEmpty, !extent.isInfinite, width > 0, height > 0 else { return nil }
        let scaleY = CGFloat(height) / extent.height
        let scaleX = CGFloat(width) / extent.width
        let scaled = image
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: scaleY,
                kCIInputAspectRatioKey: scaleX / scaleY,
            ])
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        context.render(scaled, toBitmap: &bytes, rowBytes: width * 4,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        var levels = [Float](repeating: 0, count: width * height)
        for row in 0..<height {
            let source = topFirst ? row : height - 1 - row
            for column in 0..<width {
                let index = (source * width + column) * 4
                let red = Float(bytes[index]), green = Float(bytes[index + 1]), blue = Float(bytes[index + 2])
                levels[row * width + column] = (0.299 * red + 0.587 * green + 0.114 * blue) / 255
            }
        }
        return Grey(width: width, height: height, levels: levels)
    }

    /// Whether Core Image writes the top row of a picture first when drawing it into memory. Asked of the
    /// context itself, with a picture two pixels high, rather than assumed.
    static func rendersTopRowFirst(context: CIContext) -> Bool {
        let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 1, width: 1, height: 1))
        let black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        var bytes = [UInt8](repeating: 0, count: 8)
        context.render(white.composited(over: black), toBitmap: &bytes, rowBytes: 4,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 2),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return bytes[0] > 128
    }
}

extension CGRect {
    /// The largest rectangle of the given shape (width over height) in the middle of `outer`.
    static func centred(aspect: CGFloat, in outer: CGRect) -> CGRect {
        var size = outer.size
        if size.width / size.height > aspect {
            size.width = size.height * aspect
        } else {
            size.height = size.width / aspect
        }
        return CGRect(x: outer.midX - size.width / 2, y: outer.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// The rectangle scaled about its middle.
    func scaled(by factor: CGFloat) -> CGRect {
        let size = CGSize(width: width * factor, height: height * factor)
        return CGRect(x: midX - size.width / 2, y: midY - size.height / 2, width: size.width, height: size.height)
    }

    /// The rectangle moved as little as needed to lie inside `outer`. Nil if it is larger than `outer`.
    func moved(inside outer: CGRect) -> CGRect? {
        guard width <= outer.width + 1e-6, height <= outer.height + 1e-6 else { return nil }
        let x = Swift.min(Swift.max(minX, outer.minX), outer.maxX - width)
        let y = Swift.min(Swift.max(minY, outer.minY), outer.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
