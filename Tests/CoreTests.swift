import CoreImage
import XCTest

final class EffectTests: XCTestCase {
    private let context = CIContext()

    /// A picture whose left half is red and right half is blue, so flips and distortions can be told apart.
    private func twoTone(width: CGFloat = 400, height: CGFloat = 300) -> CIImage {
        let full = CGRect(x: 0, y: 0, width: width, height: height)
        let left = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: width / 2, height: height))
        let right = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: full)
        return left.composited(over: right)
    }

    private func pixel(_ image: CIImage, x: CGFloat, y: CGFloat) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return bytes
    }

    func testEveryEffectKeepsTheExtent() {
        let image = twoTone()
        for effect in Effect.allCases {
            XCTAssertEqual(effect.apply(to: image).extent, image.extent, "\(effect.name) changed the picture's size")
        }
    }

    func testEveryEffectDrawsOpaquePixelsAtTheEdges() {
        let image = twoTone()
        for effect in Effect.allCases {
            let output = effect.apply(to: image)
            for point in [CGPoint(x: 1, y: 1), CGPoint(x: 398, y: 298), CGPoint(x: 200, y: 150)] {
                XCTAssertGreaterThan(pixel(output, x: point.x, y: point.y)[3], 250, "\(effect.name) left a hole at \(point)")
            }
        }
    }

    func testEveryEffectHasAGroupAndTheGroupsCoverThemAll() {
        let grouped = Effect.Group.allCases.flatMap(\.effects)
        XCTAssertEqual(Set(grouped), Set(Effect.allCases))
        XCTAssertEqual(grouped.count, Effect.allCases.count)
        XCTAssertEqual(Effect.Group.color.effects.first, Effect.none)
    }

    func testMirroringSwapsLeftAndRight() {
        let image = twoTone()
        let mirrored = image.mirroredHorizontally()
        XCTAssertEqual(mirrored.extent, image.extent)
        XCTAssertGreaterThan(pixel(image, x: 50, y: 150)[0], 200)
        XCTAssertGreaterThan(pixel(mirrored, x: 50, y: 150)[2], 200)
        XCTAssertGreaterThan(pixel(mirrored, x: 350, y: 150)[0], 200)
    }

    func testMirrorEffectCopiesTheLeftHalfOntoTheRight() {
        let output = Effect.mirror.apply(to: twoTone())
        XCTAssertGreaterThan(pixel(output, x: 50, y: 150)[0], 200)
        XCTAssertGreaterThan(pixel(output, x: 350, y: 150)[0], 200)
    }

    func testFillingCoversTheTargetExactly() {
        let target = CGRect(x: 0, y: 0, width: 160, height: 90)
        XCTAssertEqual(twoTone().filling(target).extent, target)
        let tall = CGRect(x: 0, y: 0, width: 90, height: 160)
        XCTAssertEqual(twoTone().filling(tall).extent, tall)
    }
}

final class SheetTests: XCTestCase {
    private func shot(width: Int, height: Int, gray: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    func testEachLayoutHasItsShape() {
        let strip = SheetMetrics(layout: .strip, shotAspect: 4.0 / 3.0)
        let row = SheetMetrics(layout: .row, shotAspect: 4.0 / 3.0)
        let grid = SheetMetrics(layout: .grid, shotAspect: 4.0 / 3.0)
        XCTAssertEqual(strip.rows, 4)
        XCTAssertEqual(row.rows, 1)
        XCTAssertEqual(grid.rows, 2)
        XCTAssertGreaterThan(strip.sheetSize.height, strip.sheetSize.width * 2)
        XCTAssertGreaterThan(row.sheetSize.width, row.sheetSize.height * 3)
        XCTAssertGreaterThan(grid.sheetSize.width, strip.sheetSize.width)
        for layout in StripLayout.allCases {
            XCTAssertEqual(layout.columns * layout.rows, 4, "\(layout) must hold four shots")
        }
        XCTAssertEqual(StripLayout.strip.dimensions, "1 × 4")
        XCTAssertEqual(StripLayout.row.dimensions, "4 × 1")
    }

    func testCellsStayInsideTheSheetAndDoNotOverlap() {
        for layout in StripLayout.allCases {
            for aspect in [4.0 / 3.0, 16.0 / 9.0, 3.0 / 4.0] as [CGFloat] {
                let metrics = SheetMetrics(layout: layout, shotAspect: aspect)
                let sheet = CGRect(origin: .zero, size: metrics.sheetSize)
                let cells = (0..<4).map(metrics.cellRect)
                for (index, cell) in cells.enumerated() {
                    XCTAssertTrue(sheet.contains(cell), "\(layout) cell \(index) leaves the sheet")
                    XCTAssertGreaterThanOrEqual(cell.minY, metrics.footer, "\(layout) cell \(index) runs into the caption")
                    for other in cells[(index + 1)...] {
                        XCTAssertFalse(cell.intersects(other), "\(layout) cells overlap")
                    }
                }
                // Shots read left to right, top to bottom: the first cell is the highest and the leftmost.
                XCTAssertEqual(cells.map(\.maxY).max(), cells[0].maxY)
                XCTAssertEqual(cells.map(\.minX).min(), cells[0].minX)
                XCTAssertEqual(cells.map(\.minY).min(), cells[3].minY)
                XCTAssertEqual(cells.map(\.maxX).max(), cells[3].maxX)
            }
        }
    }

    func testComposedSheetHasTheMeasuredSizeAndShowsTheShots() throws {
        let shots = [0.2, 0.4, 0.6, 0.8].map { shot(width: 800, height: 600, gray: $0) }
        for layout in StripLayout.allCases {
            let sheet = try XCTUnwrap(StillProcessor.composeSheet(shots, layout: layout, date: Date()))
            let size = StillProcessor.sheetSize(layout: layout, shotAspect: 800.0 / 600.0)
            XCTAssertEqual(CGFloat(sheet.width), size.width)
            XCTAssertEqual(CGFloat(sheet.height), size.height)
        }
        XCTAssertNil(StillProcessor.composeSheet([], layout: .strip, date: Date()))
    }

    func testSheetEncodesToAnImageFile() throws {
        let sheet = try XCTUnwrap(StillProcessor.composeSheet([shot(width: 400, height: 300, gray: 0.5)], layout: .grid, date: Date()))
        let encoded = try XCTUnwrap(StillProcessor.encode(sheet))
        XCTAssertFalse(encoded.data.isEmpty)
        XCTAssertNotNil(CGImageSourceCreateWithData(encoded.data as CFData, nil))
    }

    func testUprightPropertiesClearRotation() {
        let properties: [String: Any] = [
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFOrientation as String: 6, "Make": "Apple"],
        ]
        let upright = StillProcessor.uprightProperties(properties)
        XCTAssertEqual(upright[kCGImagePropertyOrientation as String] as? Int, 1)
        let tiff = upright[kCGImagePropertyTIFFDictionary as String] as? [String: Any]
        XCTAssertEqual(tiff?[kCGImagePropertyTIFFOrientation as String] as? Int, 1)
        XCTAssertEqual(tiff?["Make"] as? String, "Apple")
    }
}

final class ShotNameTests: XCTestCase {
    func testNameCarriesTheDateAndExtension() {
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = 12
        components.hour = 14; components.minute = 3; components.second = 22
        let date = Calendar.current.date(from: components)!
        XCTAssertEqual(ShotName.make(date: date, fileExtension: "heic"), "Booth 2026-12-12 at 14.03.22.heic")
    }

    func testUniqueURLAvoidsFilesAlreadyThere() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("BoothTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let first = ShotName.uniqueURL(in: folder, name: "Booth shot.heic")
        XCTAssertEqual(first.lastPathComponent, "Booth shot.heic")
        try Data([1]).write(to: first)
        let second = ShotName.uniqueURL(in: folder, name: "Booth shot.heic")
        XCTAssertEqual(second.lastPathComponent, "Booth shot 2.heic")
        try Data([1]).write(to: second)
        XCTAssertEqual(ShotName.uniqueURL(in: folder, name: "Booth shot.heic").lastPathComponent, "Booth shot 3.heic")
    }
}
