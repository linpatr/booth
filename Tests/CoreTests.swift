import AppKit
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

final class ShotClipboardTests: XCTestCase {
    /// A pasteboard of its own, so the tests never touch what the person has copied.
    private var pasteboard: NSPasteboard!
    private var folder: URL!

    override func setUpWithError() throws {
        pasteboard = NSPasteboard.withUniqueName()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("BoothClipboardTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes a picture file, red on the left and blue on the right, with the rotation flag given.
    private func writeJPEG(width: Int, height: Int, orientation: CGImagePropertyOrientation) throws -> URL {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let url = folder.appendingPathComponent("shot-\(orientation.rawValue).jpg")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func size(ofPNG data: Data) throws -> CGSize {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.png")
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return CGSize(width: image.width, height: image.height)
    }

    func testPictureFormKeepsTheFullSize() throws {
        let url = try writeJPEG(width: 320, height: 180, orientation: .up)
        let png = try XCTUnwrap(ShotClipboard.pngData(ofImageAt: url))
        XCTAssertEqual(try size(ofPNG: png), CGSize(width: 320, height: 180))
    }

    func testPictureFormIsTurnedUpright() throws {
        // A file stored on its side: the picture form must come out standing up, as it is shown.
        let url = try writeJPEG(width: 320, height: 180, orientation: .right)
        let png = try XCTUnwrap(ShotClipboard.pngData(ofImageAt: url))
        XCTAssertEqual(try size(ofPNG: png), CGSize(width: 180, height: 320))
    }

    func testAFileThatIsNotAPictureHasNoPictureForm() throws {
        let url = folder.appendingPathComponent("clip.mov")
        try Data("not a picture".utf8).write(to: url)
        XCTAssertNil(ShotClipboard.pngData(ofImageAt: url))
    }

    func testAPhotoIsOneItemWithTheFileAndThePicture() throws {
        let url = try writeJPEG(width: 320, height: 180, orientation: .up)
        let png = try XCTUnwrap(ShotClipboard.pngData(ofImageAt: url))
        XCTAssertTrue(ShotClipboard.write(fileAt: url, png: png, to: pasteboard))

        // One item, or apps would paste the shot twice.
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(files?.map(\.standardizedFileURL.path), [url.standardizedFileURL.path])
        XCTAssertEqual(pasteboard.data(forType: .png), png)
        // An app that only takes pictures gets the picture at its full size.
        let pasted = try XCTUnwrap(NSImage(pasteboard: pasteboard))
        let pixels = try XCTUnwrap(pasted.representations.first)
        XCTAssertEqual(CGSize(width: pixels.pixelsWide, height: pixels.pixelsHigh), CGSize(width: 320, height: 180))
    }

    func testAVideoIsItsFileOnly() throws {
        let url = folder.appendingPathComponent("clip.mov")
        try Data("not a picture".utf8).write(to: url)
        XCTAssertTrue(ShotClipboard.write(fileAt: url, png: nil, to: pasteboard))
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
        XCTAssertNil(pasteboard.data(forType: .png))
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(files?.map(\.lastPathComponent), ["clip.mov"])
    }

    func testCopyingReplacesWhatWasThere() throws {
        pasteboard.clearContents()
        pasteboard.setString("old", forType: .string)
        let url = folder.appendingPathComponent("clip.mov")
        try Data("not a picture".utf8).write(to: url)
        ShotClipboard.write(fileAt: url, png: nil, to: pasteboard)
        XCTAssertNil(pasteboard.string(forType: .string))
    }
}

final class ShotGridLayoutTests: XCTestCase {
    private let wide: CGFloat = 16.0 / 9.0
    private let spacing: CGFloat = 4

    /// A mix like a real library: wide photos, a tall strip, a long strip, a 2 × 2 sheet.
    private var mixed: [CGFloat?] {
        (0..<40).map { [wide, wide, 0.335, wide, 2.98, 1.31, wide, nil][$0 % 8] }
    }

    private func total(_ row: ShotGridLayout.Row) -> CGFloat {
        row.widths.reduce(0, +) + spacing * CGFloat(row.widths.count - 1)
    }

    func testEveryShotIsInExactlyOneRowAndInOrder() {
        let rows = ShotGridLayout.rows(aspectRatios: mixed, width: 1000, targetHeight: 150, spacing: spacing)
        XCTAssertEqual(rows.flatMap { Array($0.range) }, Array(0..<40))
        for row in rows { XCTAssertEqual(row.widths.count, row.range.count) }
    }

    func testFullRowsFillTheWidthExactly() {
        for width in [640, 1000, 1337.5, 2200] as [CGFloat] {
            let rows = ShotGridLayout.rows(aspectRatios: mixed, width: width, targetHeight: 150, spacing: spacing)
            XCTAssertGreaterThan(rows.count, 1)
            for row in rows.dropLast() {
                XCTAssertEqual(total(row), width, accuracy: 0.001, "a row is not as wide as the grid at \(width)")
            }
            XCTAssertLessThanOrEqual(total(rows[rows.count - 1]), width + 0.001)
        }
    }

    func testRowsStayNearTheWantedHeight() {
        let rows = ShotGridLayout.rows(aspectRatios: Array(repeating: wide, count: 60), width: 1200, targetHeight: 150, spacing: spacing)
        for row in rows {
            XCTAssertGreaterThan(row.height, 150 * 0.7)
            XCTAssertLessThan(row.height, 150 * 1.4)
        }
    }

    func testALeftoverShotIsNotBlownUpToFillTheRow() {
        // Four wide shots fill a row of 1200 at about 167 high. The fifth is left alone on the last row.
        let rows = ShotGridLayout.rows(aspectRatios: Array(repeating: wide, count: 5), width: 1200, targetHeight: 160, spacing: spacing)
        XCTAssertEqual(rows.map(\.range), [0..<4, 4..<5])
        XCTAssertEqual(rows[1].height, 160)
        XCTAssertEqual(rows[1].widths[0], (wide * 160).rounded())
        XCTAssertLessThan(total(rows[1]), 400)
    }

    func testAShotTooWideForTheGridIsShrunkToFit() {
        let rows = ShotGridLayout.rows(aspectRatios: [3.0], width: 300, targetHeight: 150, spacing: spacing)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].widths, [300])
        XCTAssertEqual(rows[0].height, 100)
    }

    func testExtremeAndUnknownShapesAreDrawnWithinLimits() {
        XCTAssertEqual(ShotGridLayout.drawnAspectRatio(nil), ShotGridLayout.unknownAspectRatio)
        XCTAssertEqual(ShotGridLayout.drawnAspectRatio(0), ShotGridLayout.unknownAspectRatio)
        XCTAssertEqual(ShotGridLayout.drawnAspectRatio(.nan), ShotGridLayout.unknownAspectRatio)
        XCTAssertEqual(ShotGridLayout.drawnAspectRatio(0.05), ShotGridLayout.aspectRatioLimits.lowerBound)
        XCTAssertEqual(ShotGridLayout.drawnAspectRatio(40), ShotGridLayout.aspectRatioLimits.upperBound)
        XCTAssertEqual(ShotGridLayout.drawnAspectRatio(1.5), 1.5)
    }

    func testNothingToShowMakesNoRows() {
        XCTAssertTrue(ShotGridLayout.rows(aspectRatios: [], width: 1000, targetHeight: 150, spacing: spacing).isEmpty)
        XCTAssertTrue(ShotGridLayout.rows(aspectRatios: mixed, width: 0, targetHeight: 150, spacing: spacing).isEmpty)
    }

    func testUpAndDownMoveToTheNearestShotInTheNextRow() {
        // Three rows of four equal shots, then one row holding a single shot.
        let rows = ShotGridLayout.rows(aspectRatios: Array(repeating: wide, count: 13), width: 1200, targetHeight: 160, spacing: spacing)
        XCTAssertEqual(rows.map(\.range), [0..<4, 4..<8, 8..<12, 12..<13])
        XCTAssertEqual(ShotGridLayout.index(from: 1, movingRows: 1, in: rows, spacing: spacing), 5)
        XCTAssertEqual(ShotGridLayout.index(from: 6, movingRows: -1, in: rows, spacing: spacing), 2)
        // From the far end of a full row, down lands on the only shot of the short last row.
        XCTAssertEqual(ShotGridLayout.index(from: 11, movingRows: 1, in: rows, spacing: spacing), 12)
        XCTAssertEqual(ShotGridLayout.index(from: 12, movingRows: -1, in: rows, spacing: spacing), 8)
        // There is nowhere to go above the first row or below the last.
        XCTAssertNil(ShotGridLayout.index(from: 2, movingRows: -1, in: rows, spacing: spacing))
        XCTAssertNil(ShotGridLayout.index(from: 12, movingRows: 1, in: rows, spacing: spacing))
        XCTAssertNil(ShotGridLayout.index(from: 99, movingRows: 1, in: rows, spacing: spacing))
    }

    func testDownFromAWideShotPicksTheShotUnderItsMiddle() {
        // A long strip over three shots: its middle is over the second of them.
        let rows = [
            ShotGridLayout.Row(range: 0..<1, height: 100, widths: [608]),
            ShotGridLayout.Row(range: 1..<4, height: 100, widths: [200, 200, 200]),
        ]
        XCTAssertEqual(ShotGridLayout.index(from: 0, movingRows: 1, in: rows, spacing: spacing), 2)
        XCTAssertEqual(ShotGridLayout.index(from: 3, movingRows: -1, in: rows, spacing: spacing), 0)
    }

    func testThumbnailHeightsComeInSteps() {
        XCTAssertEqual(ShotGridLayout.thumbnailPixelHeight(tileHeight: 90, scale: 2), 192)
        XCTAssertEqual(ShotGridLayout.thumbnailPixelHeight(tileHeight: 96, scale: 2), 192)
        XCTAssertEqual(ShotGridLayout.thumbnailPixelHeight(tileHeight: 150, scale: 2), 432)
        XCTAssertEqual(ShotGridLayout.thumbnailPixelHeight(tileHeight: 150, scale: 1), 192)
        // Larger than the largest step still gets the largest step.
        XCTAssertEqual(ShotGridLayout.thumbnailPixelHeight(tileHeight: 900, scale: 2), 960)
    }
}
