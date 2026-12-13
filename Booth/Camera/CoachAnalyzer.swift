import CoreImage
import Foundation
import Vision

/// Measures what the photo coach judges (see `PhotoCoach`): where the faces are, how the largest one is turned,
/// and the light on it and around it.
///
/// It works on a small copy of the frame, on its own queue, a few times a second. Vision finds the faces and
/// their angles on the Mac. The brightness is read from the same small copy. Nothing is kept.
final class CoachAnalyzer: @unchecked Sendable {
    /// The width the frame is reduced to. A larger copy finds no smaller faces: Vision's own limit comes first.
    static let workingWidth: CGFloat = 640

    private let context: CIContext
    private let queue = DispatchQueue(label: "com.pats.booth.coach", qos: .utility)
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    init(context: CIContext) {
        self.context = context
    }

    /// Measures one frame. Nil when no face was found.
    func measure(_ frame: CIImage) async -> PhotoCoach.Reading? {
        nonisolated(unsafe) let frame = frame
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.measureNow(frame))
            }
        }
    }

    private func measureNow(_ frame: CIImage) -> PhotoCoach.Reading? {
        let extent = frame.extent
        guard extent.width > 0, extent.height > 0, !extent.isInfinite else { return nil }
        let scale = min(1, Self.workingWidth / extent.width)
        let small = frame
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let bounds = CGRect(x: 0, y: 0, width: (extent.width * scale).rounded(.down), height: (extent.height * scale).rounded(.down))
        guard let image = context.createCGImage(small, from: bounds, format: .RGBA8, colorSpace: space) else { return nil }

        // Faces, then the landmarks of the same faces. The first request gives the angles.
        let rectangles = VNDetectFaceRectanglesRequest()
        rectangles.revision = VNDetectFaceRectanglesRequestRevision3
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([rectangles])
        let found = (rectangles.results ?? [])
            .filter { $0.confidence > 0.5 && $0.boundingBox.height > 0.05 }
            .sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
        guard let face = found.first else { return nil }

        let landmarks = VNDetectFaceLandmarksRequest()
        landmarks.revision = VNDetectFaceLandmarksRequestRevision3
        landmarks.inputFaceObservations = [face]
        try? handler.perform([landmarks])
        let marked = landmarks.results?.first

        // Vision measures from the bottom left. The coach, like the screen, from the top left.
        func topLeft(_ box: CGRect) -> CGRect {
            CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        }
        let box = topLeft(face.boundingBox)

        var eyeLine: CGFloat?
        if let left = marked?.landmarks?.leftPupil?.normalizedPoints.first,
           let right = marked?.landmarks?.rightPupil?.normalizedPoints.first {
            let inFace = (left.y + right.y) / 2
            eyeLine = 1 - (face.boundingBox.minY + inFace * face.boundingBox.height)
        }

        func degrees(_ value: NSNumber?) -> Double? {
            value.map { $0.doubleValue * 180 / .pi }
        }

        guard let light = Brightness(image: image, space: space) else { return nil }
        // The middle of the face: in from the sides, and below the brows to above the chin, so that hair and
        // the background around the face are not counted.
        let middle = CGRect(
            x: box.minX + box.width * 0.2,
            y: box.minY + box.height * 0.25,
            width: box.width * 0.6,
            height: box.height * 0.6
        )
        let halves = middle.divided(atDistance: middle.width / 2, from: .minXEdge)
        let around = box.insetBy(dx: -box.width * 0.3, dy: -box.height * 0.3)
        let face0 = light.mean(in: middle)

        return PhotoCoach.Reading(
            faceBox: box,
            eyeLine: eyeLine,
            roll: degrees(face.roll),
            yaw: degrees(face.yaw),
            pitch: degrees(face.pitch),
            faceBrightness: face0.mean,
            leftBrightness: light.mean(in: halves.slice).mean,
            rightBrightness: light.mean(in: halves.remainder).mean,
            backgroundBrightness: light.mean(outside: around),
            clipped: face0.clipped,
            otherFaces: found.dropFirst().map { topLeft($0.boundingBox) }
        )
    }
}

/// The brightness of each pixel of a small picture, read once, then averaged over parts of it.
private struct Brightness {
    let width: Int
    let height: Int
    /// Rows from the top, as on screen.
    private var values: [Float]

    init?(image: CGImage, space: CGColorSpace) {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        // Drawn into memory with the top row first, so rows count down from the top, as on screen.
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var values = [Float](repeating: 0, count: width * height)
        for index in 0..<(width * height) {
            let r = Float(pixels[index * 4]), g = Float(pixels[index * 4 + 1]), b = Float(pixels[index * 4 + 2])
            values[index] = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
        }
        self.width = width
        self.height = height
        self.values = values
    }

    private func pixels(in rect: CGRect) -> (x: Range<Int>, y: Range<Int>) {
        let x0 = max(0, min(width, Int((rect.minX * CGFloat(width)).rounded(.down))))
        let x1 = max(x0, min(width, Int((rect.maxX * CGFloat(width)).rounded(.up))))
        let y0 = max(0, min(height, Int((rect.minY * CGFloat(height)).rounded(.down))))
        let y1 = max(y0, min(height, Int((rect.maxY * CGFloat(height)).rounded(.up))))
        return (x0..<x1, y0..<y1)
    }

    /// The mean brightness inside a box given in fractions from the top left, and the share that is pure white.
    func mean(in rect: CGRect) -> (mean: Double, clipped: Double) {
        let area = pixels(in: rect)
        var sum: Float = 0
        var white = 0
        var count = 0
        for y in area.y {
            for x in area.x {
                let value = values[y * width + x]
                sum += value
                if value > 0.97 { white += 1 }
                count += 1
            }
        }
        guard count > 0 else { return (0, 0) }
        return (Double(sum) / Double(count), Double(white) / Double(count))
    }

    /// The mean brightness of everything outside a box.
    func mean(outside rect: CGRect) -> Double {
        let area = pixels(in: rect)
        var total: Float = 0
        for value in values { total += value }
        var inside: Float = 0
        for y in area.y {
            for x in area.x { inside += values[y * width + x] }
        }
        let count = width * height - area.x.count * area.y.count
        guard count > 0 else { return 0 }
        return Double(total - inside) / Double(count)
    }
}
