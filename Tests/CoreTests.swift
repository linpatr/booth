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

final class ShotRatioTests: XCTestCase {
    private let context = CIContext()
    private let iPhone = CGSize(width: 1920, height: 1080)
    private let fourByThree = CGSize(width: 1920, height: 1440)

    private func pixel(_ image: CIImage, x: CGFloat, y: CGFloat) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return bytes
    }

    func testCutsFromAnIPhonePicture() {
        XCTAssertEqual(ShotRatio.full.cropRect(in: iPhone), CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(ShotRatio.wide.cropRect(in: iPhone), CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(ShotRatio.standard.cropRect(in: iPhone), CGRect(x: 240, y: 0, width: 1440, height: 1080))
        XCTAssertEqual(ShotRatio.square.cropRect(in: iPhone), CGRect(x: 420, y: 0, width: 1080, height: 1080))
        XCTAssertEqual(ShotRatio.upright.cropRect(in: iPhone), CGRect(x: 528, y: 0, width: 864, height: 1080))
    }

    func testCutsFromAFourByThreePicture() {
        XCTAssertEqual(ShotRatio.wide.cropRect(in: fourByThree), CGRect(x: 0, y: 180, width: 1920, height: 1080))
        XCTAssertEqual(ShotRatio.standard.cropRect(in: fourByThree), CGRect(x: 0, y: 0, width: 1920, height: 1440))
        XCTAssertEqual(ShotRatio.square.cropRect(in: fourByThree), CGRect(x: 240, y: 0, width: 1440, height: 1440))
        XCTAssertEqual(ShotRatio.upright.cropRect(in: fourByThree), CGRect(x: 384, y: 0, width: 1152, height: 1440))
    }

    func testEveryCutIsInsideCenteredEvenAndTheRightShape() {
        let sizes = [iPhone, fourByThree, CGSize(width: 1280, height: 720), CGSize(width: 640, height: 480),
                     CGSize(width: 1281, height: 721), CGSize(width: 1080, height: 1920), CGSize(width: 3840, height: 2160),
                     CGSize(width: 1552, height: 1552), CGSize(width: 333, height: 1001)]
        for size in sizes {
            let whole = CGRect(origin: .zero, size: size)
            for ratio in ShotRatio.standardShapes {
                let piece = ratio.cropRect(in: size)
                XCTAssertTrue(whole.contains(piece), "\(ratio) of \(size)")
                guard piece != whole else { continue }
                // One side is kept whole and the other is cut to an even length.
                let cutLength = piece.width < size.width ? piece.width : piece.height
                XCTAssertEqual(cutLength.truncatingRemainder(dividingBy: 2), 0, "\(ratio) of \(size)")
                XCTAssertTrue(piece.width == size.width || piece.height == size.height, "\(ratio) of \(size)")
                XCTAssertEqual(piece.midX, whole.midX, accuracy: 1, "\(ratio) of \(size)")
                XCTAssertEqual(piece.midY, whole.midY, accuracy: 1, "\(ratio) of \(size)")
                // Off by at most the one pixel the even length can cost.
                let wanted = ratio.value!
                let shortSide = min(piece.width, piece.height)
                XCTAssertEqual(piece.width / piece.height, wanted, accuracy: 2 * max(wanted, 1) / shortSide, "\(ratio) of \(size)")
            }
        }
    }

    func testASizeNotYetKnownIsLeftAlone() {
        for ratio in ShotRatio.allCases {
            XCTAssertEqual(ratio.cropRect(in: .zero), .zero)
        }
    }

    func testTheShapeTheCameraAlreadyHasIsOfferedOnce() {
        XCTAssertEqual(ShotRatio.choices(for: iPhone), [.full, .standard, .square, .upright])
        XCTAssertEqual(ShotRatio.choices(for: fourByThree), [.full, .wide, .square, .upright])
        // A 3:2 camera has none of the standard shapes, so all of them cut something.
        XCTAssertEqual(ShotRatio.choices(for: CGSize(width: 1620, height: 1080)), [.full, .wide, .standard, .square, .upright])
        // Before the camera's size is known, everything is on offer.
        XCTAssertEqual(ShotRatio.choices(for: .zero), [.full, .wide, .standard, .square, .upright])
    }

    func testAChoiceTheCameraAlreadyHasCountsAsTheWholePicture() {
        XCTAssertEqual(ShotRatio.wide.resolved(for: iPhone), .full)
        XCTAssertEqual(ShotRatio.wide.resolved(for: fourByThree), .wide)
        XCTAssertEqual(ShotRatio.standard.resolved(for: fourByThree), .full)
        XCTAssertEqual(ShotRatio.square.resolved(for: iPhone), .square)
        XCTAssertEqual(ShotRatio.full.resolved(for: iPhone), .full)
        XCTAssertEqual(ShotRatio.square.resolved(for: .zero), .square)
        // Every resolved choice is one of the choices on offer.
        for size in [iPhone, fourByThree, CGSize(width: 1620, height: 1080), .zero] {
            for ratio in ShotRatio.allCases {
                XCTAssertTrue(ShotRatio.choices(for: size).contains(ratio.resolved(for: size)), "\(ratio) for \(size)")
            }
        }
    }

    func testTitlesNameTheShape() {
        XCTAssertEqual(ShotRatio.full.shortTitle(for: iPhone), "16:9")
        XCTAssertEqual(ShotRatio.full.shortTitle(for: fourByThree), "4:3")
        XCTAssertEqual(ShotRatio.full.shortTitle(for: CGSize(width: 1000, height: 617)), "Full")
        XCTAssertEqual(ShotRatio.full.shortTitle(for: .zero), "Full")
        XCTAssertEqual(ShotRatio.square.shortTitle(for: iPhone), "1:1")
        XCTAssertEqual(ShotRatio.upright.shortTitle(for: .zero), "4:5")

        XCTAssertEqual(ShotRatio.full.menuTitle(for: iPhone), "16:9   Whole Picture")
        XCTAssertEqual(ShotRatio.full.menuTitle(for: CGSize(width: 1000, height: 617)), "Whole Picture")
        XCTAssertEqual(ShotRatio.standard.menuTitle(for: iPhone), "4:3   Standard")
        XCTAssertEqual(ShotRatio.upright.menuTitle(for: iPhone), "4:5   Upright")
        // A camera that is a few pixels off a standard shape still gets its name.
        XCTAssertEqual(ShotRatio.numbers(of: CGSize(width: 1920, height: 1088)), "16:9")
    }

    func testCuttingAPictureKeepsItsMiddle() {
        // Blue at the sides and red in the middle 1080 pixels, which is exactly what a square cut keeps.
        let whole = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let middle = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 420, y: 0, width: 1080, height: 1080))
        let picture = middle.composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: whole))
        // A corner that is not at zero must not move the cut.
        let moved = picture.transformed(by: CGAffineTransform(translationX: 37, y: -12))

        for source in [picture, moved] {
            let cut = source.cut(to: .square)
            XCTAssertEqual(cut.extent, CGRect(x: 0, y: 0, width: 1080, height: 1080))
            for x in [0.0, 540.0, 1079.0] {
                let color = pixel(cut, x: x, y: 540)
                XCTAssertGreaterThan(color[0], 200, "x \(x)")
                XCTAssertLessThan(color[2], 60, "x \(x)")
            }
        }
        // The whole picture and the shape it already has come back untouched.
        XCTAssertEqual(moved.cut(to: .full).extent, moved.extent)
        XCTAssertEqual(moved.cut(to: .wide).extent, moved.extent)
    }

    func testEveryEffectKeepsTheShapeOfACutPicture() {
        let picture = CIImage(color: CIColor(red: 0.4, green: 0.6, blue: 0.8)).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        for ratio in ShotRatio.standardShapes {
            let cut = picture.cut(to: ratio)
            for effect in Effect.allCases {
                XCTAssertEqual(effect.apply(to: cut).extent, cut.extent, "\(effect) on \(ratio)")
            }
        }
    }

    func testAStripOfEachShapeFitsTheGridWhole() {
        // The tallest sheet is a column of four upright shots, and the widest is a row of four wide ones.
        for ratio in ShotRatio.standardShapes {
            let piece = ratio.cropRect(in: iPhone).size
            for layout in StripLayout.allCases where layout != .row {
                let sheet = StillProcessor.sheetSize(layout: layout, shotAspect: piece.width / piece.height)
                let shape = sheet.width / sheet.height
                XCTAssertEqual(ShotGridLayout.drawnAspectRatio(shape), shape, accuracy: 0.0001, "\(layout) of \(ratio)")
            }
        }
    }

    func testMetadataSizesFollowTheCut() {
        let properties: [String: Any] = [
            kCGImagePropertyPixelWidth as String: 4032,
            kCGImagePropertyPixelHeight as String: 3024,
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifPixelXDimension as String: 4032,
                kCGImagePropertyExifPixelYDimension as String: 3024,
                "LensModel": "Back Camera",
            ],
            "Other": "kept",
        ]
        let cut = ShotRatio.properties(properties, resizedTo: CGSize(width: 3024, height: 3024))
        XCTAssertEqual(cut[kCGImagePropertyPixelWidth as String] as? Int, 3024)
        XCTAssertEqual(cut[kCGImagePropertyPixelHeight as String] as? Int, 3024)
        let exif = cut[kCGImagePropertyExifDictionary as String] as? [String: Any]
        XCTAssertEqual(exif?[kCGImagePropertyExifPixelXDimension as String] as? Int, 3024)
        XCTAssertEqual(exif?[kCGImagePropertyExifPixelYDimension as String] as? Int, 3024)
        XCTAssertEqual(exif?["LensModel"] as? String, "Back Camera")
        XCTAssertEqual(cut["Other"] as? String, "kept")
        // Sizes that were never recorded are not made up.
        XCTAssertNil(ShotRatio.properties(["Other": "kept"], resizedTo: CGSize(width: 10, height: 10))[kCGImagePropertyPixelWidth as String])
    }
}

final class ShotZoomTests: XCTestCase {
    private let context = CIContext()

    private func pixel(_ image: CIImage, x: CGFloat, y: CGFloat) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return bytes
    }

    /// Blue, with a red block over the middle half each way, and a small green square up and to the right of
    /// the middle, so that a zoom can be told from a flip or a slide.
    private func target() -> CIImage {
        let whole = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: whole)
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 480, y: 270, width: 960, height: 540))
        let green = CIImage(color: CIColor(red: 0, green: 1, blue: 0)).cropped(to: CGRect(x: 1200, y: 600, width: 40, height: 40))
        return green.composited(over: red.composited(over: blue))
    }

    private func isRed(_ color: [UInt8]) -> Bool { color[0] > 200 && color[1] < 60 && color[2] < 60 }
    private func isBlue(_ color: [UInt8]) -> Bool { color[2] > 200 && color[0] < 60 && color[1] < 60 }
    private func isGreen(_ color: [UInt8]) -> Bool { color[1] > 200 && color[0] < 60 && color[2] < 60 }

    func testZoomStaysWithinItsRange() {
        XCTAssertEqual(ShotZoom.clamped(0.5), 1)
        XCTAssertEqual(ShotZoom.clamped(7), 3)
        XCTAssertEqual(ShotZoom.clamped(.nan), 1)
        XCTAssertEqual(ShotZoom.clamped(.infinity), 1)
        XCTAssertEqual(ShotZoom.clamped(1.234), 1.23, accuracy: 0.0001)
        XCTAssertEqual(ShotZoom.presets.first, ShotZoom.range.lowerBound)
        XCTAssertEqual(ShotZoom.presets.last, ShotZoom.range.upperBound)
        XCTAssertEqual(ShotZoom.presets, ShotZoom.presets.sorted())
    }

    func testAKeyPressGoesToTheNextStep() {
        XCTAssertEqual(ShotZoom.stepped(1, by: 1), 1.5)
        XCTAssertEqual(ShotZoom.stepped(1.5, by: 1), 2)
        XCTAssertEqual(ShotZoom.stepped(2, by: 1), 3)
        XCTAssertEqual(ShotZoom.stepped(3, by: 1), 3)
        XCTAssertEqual(ShotZoom.stepped(3, by: -1), 2)
        XCTAssertEqual(ShotZoom.stepped(1.5, by: -1), 1)
        XCTAssertEqual(ShotZoom.stepped(1, by: -1), 1)
        // From between two steps, as a pinch leaves it.
        XCTAssertEqual(ShotZoom.stepped(1.7, by: 1), 2)
        XCTAssertEqual(ShotZoom.stepped(1.7, by: -1), 1.5)
        XCTAssertEqual(ShotZoom.stepped(1, by: 2), 2)
        XCTAssertEqual(ShotZoom.stepped(1.7, by: 0), 1.7, accuracy: 0.0001)
    }

    func testTheStepInUseIsTheHighestOneReached() {
        XCTAssertEqual(ShotZoom.preset(holding: 1), 1)
        XCTAssertEqual(ShotZoom.preset(holding: 1.49), 1)
        XCTAssertEqual(ShotZoom.preset(holding: 1.5), 1.5)
        XCTAssertEqual(ShotZoom.preset(holding: 1.7), 1.5)
        XCTAssertEqual(ShotZoom.preset(holding: 2.9), 2)
        XCTAssertEqual(ShotZoom.preset(holding: 3), 3)
    }

    func testLabels() {
        XCTAssertEqual(ShotZoom.label(1), "1×")
        XCTAssertEqual(ShotZoom.label(1.5), "1.5×")
        XCTAssertEqual(ShotZoom.label(2.26), "2.3×")
        XCTAssertEqual(ShotZoom.label(2.96), "3×")
        XCTAssertEqual(ShotZoom.number(2), "2")
        XCTAssertEqual(ShotZoom.number(1.5), "1.5")
    }

    func testThePartLeftInViewIsTheMiddle() {
        let size = CGSize(width: 1920, height: 1080)
        XCTAssertEqual(ShotZoom.visibleRect(in: size, zoom: 1), CGRect(origin: .zero, size: size))
        XCTAssertEqual(ShotZoom.visibleRect(in: size, zoom: 2), CGRect(x: 480, y: 270, width: 960, height: 540))
        XCTAssertEqual(ShotZoom.visibleRect(in: size, zoom: 3), CGRect(x: 640, y: 360, width: 640, height: 360))
    }

    func testNoZoomGivesThePictureBackUntouched() {
        let picture = target()
        XCTAssertTrue(picture.zoomed(by: 1) === picture)
        XCTAssertTrue(picture.zoomed(by: 0.4) === picture)
    }

    func testZoomKeepsTheSizeAndFillsItWithTheMiddle() {
        let picture = target()
        // A corner that is not at zero must not change the result.
        let moved = picture.transformed(by: CGAffineTransform(translationX: -50, y: 31))
        for (source, dx, dy) in [(picture, 0.0, 0.0), (moved, -50.0, 31.0)] {
            let twice = source.zoomed(by: 2)
            XCTAssertEqual(twice.extent, source.extent)
            // At 2× the red block, which was the middle half, fills the frame to its corners.
            for (x, y) in [(6.0, 6.0), (1913.0, 6.0), (6.0, 1073.0), (1913.0, 1073.0), (700.0, 300.0)] {
                XCTAssertTrue(isRed(pixel(twice, x: x + dx, y: y + dy)), "2× at \(x), \(y)")
            }
            // The green square moves away from the middle by the zoom, and grows: (1200...1240, 600...640)
            // becomes (1440...1520, 660...740).
            XCTAssertTrue(isGreen(pixel(twice, x: 1480 + dx, y: 700 + dy)))
            XCTAssertTrue(isRed(pixel(twice, x: 1220 + dx, y: 620 + dy)))
            XCTAssertTrue(isRed(pixel(twice, x: 1425 + dx, y: 700 + dy)))
            XCTAssertTrue(isRed(pixel(twice, x: 1535 + dx, y: 700 + dy)))

            // At 1.5× the red block's left edge moves from 480 to 240.
            let half = source.zoomed(by: 1.5)
            XCTAssertEqual(half.extent, source.extent)
            XCTAssertTrue(isBlue(pixel(half, x: 225 + dx, y: 540 + dy)))
            XCTAssertTrue(isRed(pixel(half, x: 255 + dx, y: 540 + dy)))
        }
    }

    func testZoomLeavesNoEmptyEdge() {
        let picture = CIImage(color: CIColor(red: 0.2, green: 0.7, blue: 0.4)).cropped(to: CGRect(x: 0, y: 0, width: 641, height: 361))
        for zoom in [1.01, 1.5, 2.37, 3.0] {
            let zoomed = picture.zoomed(by: zoom)
            XCTAssertEqual(zoomed.extent, picture.extent)
            for (x, y) in [(0.0, 0.0), (640.0, 0.0), (0.0, 360.0), (640.0, 360.0), (320.0, 0.0), (0.0, 180.0)] {
                XCTAssertEqual(pixel(zoomed, x: x, y: y)[3], 255, "\(zoom)× at \(x), \(y)")
            }
        }
    }

    func testEveryEffectKeepsTheSizeOfAZoomedPicture() {
        let picture = target().cut(to: .square).zoomed(by: 2)
        XCTAssertEqual(picture.extent, CGRect(x: 0, y: 0, width: 1080, height: 1080))
        for effect in Effect.allCases {
            XCTAssertEqual(effect.apply(to: picture).extent, picture.extent, "\(effect)")
        }
    }

    func testACameraStillIsCutAndZoomedLikeThePreview() throws {
        let encoded = try XCTUnwrap(StillProcessor.encode(target(), context: context))
        // No cut and no zoom: the still as the camera gave it.
        let plain = try XCTUnwrap(StillProcessor.image(fromPhotoData: encoded.data, mirrored: false, effect: .none))
        XCTAssertEqual(plain.extent, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertTrue(isBlue(pixel(plain, x: 100, y: 100)))

        // Cut square, the still is 1080 wide and starts 420 in. Zoomed twice, its middle half fills it:
        // that is 690...1230 across in the camera's picture, all inside the red block.
        let framed = try XCTUnwrap(StillProcessor.image(fromPhotoData: encoded.data, mirrored: false, effect: .none, ratio: .square, zoom: 2))
        XCTAssertEqual(framed.extent, CGRect(x: 0, y: 0, width: 1080, height: 1080))
        for (x, y) in [(8.0, 8.0), (1071.0, 8.0), (8.0, 1071.0), (1071.0, 1071.0)] {
            XCTAssertTrue(isRed(pixel(framed, x: x, y: y)), "at \(x), \(y)")
        }
        // Mirrored, the green square, which was right of the middle, is left of it.
        let mirrored = try XCTUnwrap(StillProcessor.image(fromPhotoData: encoded.data, mirrored: true, effect: .none, zoom: 2))
        XCTAssertTrue(isGreen(pixel(mirrored, x: 1919 - 1480, y: 700)))
    }
}

final class LensZoomTests: XCTestCase {
    func testTheWideScaleStartsAtTheUltraWideLens() {
        let wide = ShotZoom.Scale.wide
        XCTAssertEqual(wide.range, 0.5...3)
        XCTAssertEqual(wide.presets.first, wide.range.lowerBound)
        XCTAssertEqual(wide.presets.last, wide.range.upperBound)
        XCTAssertEqual(wide.presets, wide.presets.sorted())
        XCTAssertTrue(wide.presets.contains(1))
        XCTAssertEqual(ShotZoom.clamped(0.2, in: wide), 0.5)
        XCTAssertEqual(ShotZoom.clamped(0.74, in: wide), 0.74, accuracy: 0.0001)
        XCTAssertEqual(ShotZoom.clamped(9, in: wide), 3)
        // The standard scale never goes below the whole picture.
        XCTAssertEqual(ShotZoom.clamped(0.5), 1)
        XCTAssertEqual(ShotZoom.clamped(.nan, in: wide), 1)
    }

    func testKeysStepThroughTheWideScale() {
        let wide = ShotZoom.Scale.wide
        XCTAssertEqual(ShotZoom.stepped(1, by: -1, in: wide), 0.5)
        XCTAssertEqual(ShotZoom.stepped(0.5, by: -1, in: wide), 0.5)
        XCTAssertEqual(ShotZoom.stepped(0.5, by: 1, in: wide), 1)
        XCTAssertEqual(ShotZoom.stepped(0.7, by: 1, in: wide), 1)
        XCTAssertEqual(ShotZoom.stepped(0.7, by: -1, in: wide), 0.5)
        XCTAssertEqual(ShotZoom.stepped(1, by: 1, in: wide), 2)
        XCTAssertEqual(ShotZoom.stepped(0.5, by: 3, in: wide), 3)
        XCTAssertEqual(ShotZoom.preset(holding: 0.5, in: wide), 0.5)
        XCTAssertEqual(ShotZoom.preset(holding: 0.9, in: wide), 0.5)
        XCTAssertEqual(ShotZoom.preset(holding: 1.6, in: wide), 1)
        XCTAssertEqual(ShotZoom.label(0.5), "0.5×")
        XCTAssertEqual(ShotZoom.label(0.74), "0.7×")
    }

    func testBelowOneTheUltraWideLensIsAsked() {
        // The ultra wide lens at its whole picture is 0.5×, and it zooms to reach anything up to 1×.
        XCTAssertEqual(ShotZoom.lensSetting(for: 0.5, hasUltraWide: true), .init(ultraWide: true, factor: 1))
        XCTAssertEqual(ShotZoom.lensSetting(for: 0.75, hasUltraWide: true), .init(ultraWide: true, factor: 1.5))
        XCTAssertEqual(ShotZoom.lensSetting(for: 0.1, hasUltraWide: true), .init(ultraWide: true, factor: 1))
        // From 1× up, the main lens.
        XCTAssertEqual(ShotZoom.lensSetting(for: 1, hasUltraWide: true), .init(ultraWide: false, factor: 1))
        XCTAssertEqual(ShotZoom.lensSetting(for: 2, hasUltraWide: true), .init(ultraWide: false, factor: 2))
        XCTAssertEqual(ShotZoom.lensSetting(for: 7, hasUltraWide: true), .init(ultraWide: false, factor: 3))
        // A camera with one lens is never asked for another.
        XCTAssertEqual(ShotZoom.lensSetting(for: 0.5, hasUltraWide: false), .init(ultraWide: false, factor: 1))
        XCTAssertEqual(ShotZoom.lensSetting(for: 2.5, hasUltraWide: false), .init(ultraWide: false, factor: 2.5))
    }

    func testALensSettingReadsBackAsTheZoomThatAskedForIt() {
        for zoom in stride(from: CGFloat(0.5), through: 3, by: 0.05) {
            let setting = ShotZoom.lensSetting(for: zoom, hasUltraWide: true)
            XCTAssertGreaterThanOrEqual(setting.factor, 1)
            XCTAssertEqual(ShotZoom.zoom(for: setting), ShotZoom.clamped(zoom, in: .wide), accuracy: 0.006, "\(zoom)")
        }
        // A setting made elsewhere: the ultra wide lens zoomed to 4 shows what the main lens shows at 2×.
        XCTAssertEqual(ShotZoom.zoom(for: .init(ultraWide: true, factor: 4)), 2)
        XCTAssertEqual(ShotZoom.zoom(for: .init(ultraWide: false, factor: 1)), 1)
    }
}

final class BurstTests: XCTestCase {
    func testTheChoicesStartAtOnePhoto() {
        XCTAssertEqual(Burst.choices.first, 1)
        XCTAssertEqual(Burst.choices, Burst.choices.sorted())
        XCTAssertEqual(Set(Burst.choices).count, Burst.choices.count)
        XCTAssertFalse(Burst.isOn(1))
        XCTAssertTrue(Burst.choices.dropFirst().allSatisfy(Burst.isOn))
    }

    func testAStoredValueThatIsNotAChoiceIsOnePhoto() {
        XCTAssertEqual(Burst.count(fromStored: nil), 1)
        XCTAssertEqual(Burst.count(fromStored: 0), 1)
        XCTAssertEqual(Burst.count(fromStored: -3), 1)
        XCTAssertEqual(Burst.count(fromStored: 4), 1)
        XCTAssertEqual(Burst.count(fromStored: 500), 1)
        for choice in Burst.choices {
            XCTAssertEqual(Burst.count(fromStored: choice), choice)
        }
    }

    func testTitles() {
        XCTAssertEqual(Burst.title(1), "Off")
        XCTAssertEqual(Burst.title(0), "Off")
        XCTAssertEqual(Burst.title(5), "5 Photos")
        XCTAssertEqual(Burst.title(10), "10 Photos")
    }

    func testTheLengthCountsTheGapsBetweenPhotos() {
        XCTAssertEqual(Burst.length(of: 1), .zero)
        XCTAssertEqual(Burst.length(of: 0), .zero)
        XCTAssertEqual(Burst.length(of: 3), Burst.interval * 2)
        // The longest burst is over in a few seconds.
        XCTAssertLessThan(Burst.length(of: Burst.choices.max() ?? 1), .seconds(4))
    }
}

final class StillMatchTests: XCTestCase {
    private let context = CIContext(options: [.cacheIntermediates: false])

    /// A soft, uneven pattern, like a room, with large shapes and some finer detail. It is the same wherever it
    /// is drawn: `origin` picks the part of it.
    private func scene(width: CGFloat, height: CGFloat, origin: CGPoint = .zero) -> CIImage {
        let random = CIFilter(name: "CIRandomGenerator")!.outputImage!
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        let shapes = random
            .transformed(by: CGAffineTransform(scaleX: 40, y: 40))
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 60])
        let detail = random
            .transformed(by: CGAffineTransform(translationX: 300, y: 300).scaledBy(x: 5, y: 5))
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 6])
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.3)])
        let noise = detail.composited(over: shapes)
        let rect = CGRect(origin: origin, size: CGSize(width: width, height: height))
        return noise.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
    }

    /// The part of `image` in `rect`, scaled to `size`, as a camera's video would show it.
    private func video(of image: CIImage, rect: CGRect, size: CGSize) -> CIImage {
        image.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            .transformed(by: CGAffineTransform(scaleX: size.width / rect.width, y: size.height / rect.height))
    }

    private func assertClose(_ a: CGRect, _ b: CGRect, within tolerance: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] {
            XCTAssertEqual(x, y, accuracy: tolerance, "\(a) vs \(b)", file: file, line: line)
        }
    }

    func testAFourByThreeStillIsCutToTheSixteenByNineVideo() throws {
        let still = scene(width: 2400, height: 1800)
        let shown = CGRect(x: 0, y: 225, width: 2400, height: 1350)
        let frame = video(of: still, rect: shown, size: CGSize(width: 960, height: 540))
        let match = try XCTUnwrap(StillMatch.find(in: still, reference: frame, context: context))
        XCTAssertGreaterThan(match.score, 0.95)
        assertClose(match.rect, shown, within: 2400 * 0.03)
    }

    func testAStillTakenWithoutThePhonesZoomIsCutByTheZoom() throws {
        let still = scene(width: 2400, height: 1800)
        // The video is zoomed twice: the middle half of the 16:9 part.
        let shown = CGRect(x: 600, y: 562.5, width: 1200, height: 675)
        let frame = video(of: still, rect: shown, size: CGSize(width: 960, height: 540))
        let match = try XCTUnwrap(StillMatch.find(in: still, reference: frame, lensZoom: 2, context: context))
        XCTAssertGreaterThan(match.score, 0.95)
        assertClose(match.rect, shown, within: 2400 * 0.03)
    }

    func testAVideoTrimmedOffTheMiddleIsFound() throws {
        let still = scene(width: 2400, height: 1800)
        // Trimmed to 90% for steadiness, and a little left of the middle and up.
        let shown = CGRect(x: 60, y: 330, width: 2160, height: 1215)
        let frame = video(of: still, rect: shown, size: CGSize(width: 960, height: 540))
        let match = try XCTUnwrap(StillMatch.find(in: still, reference: frame, context: context))
        XCTAssertGreaterThan(match.score, 0.9)
        assertClose(match.rect, shown, within: 2400 * 0.03)
    }

    func testAStillSqueezedToAnotherHeightIsFoundAndUnsqueezed() throws {
        // The still shows 1900 rows of the scene in 1800, as an iPhone's video-sized still did.
        let scene = scene(width: 2400, height: 1900)
        let squeeze = 1800.0 / 1900
        let still = scene.transformed(by: CGAffineTransform(scaleX: 1, y: squeeze))
        let shown = CGRect(x: 0, y: 275, width: 2400, height: 1350)
        let frame = video(of: scene, rect: shown, size: CGSize(width: 960, height: 540))
        let match = try XCTUnwrap(StillMatch.find(in: still, reference: frame, context: context))
        XCTAssertGreaterThan(match.score, 0.9)
        let expected = CGRect(x: 0, y: 275 * squeeze, width: 2400, height: 1350 * squeeze)
        assertClose(match.rect, expected, within: 2400 * 0.015)

        let encoded = try XCTUnwrap(StillProcessor.encode(still, context: context))
        let used = StillProcessor.matchedImage(fromPhotoData: encoded.data, reference: frame, lensZoom: 1, mirrored: false,
                                               effect: .none, ratio: .full, zoom: 1, context: context)
        let image = try XCTUnwrap(used.image, used.note)
        XCTAssertEqual(image.extent.width / image.extent.height, 16.0 / 9, accuracy: 0.005, used.note)
    }

    func testAStillOfSomethingElseDoesNotMatch() throws {
        let still = scene(width: 2400, height: 1800)
        let elsewhere = scene(width: 2400, height: 1350, origin: CGPoint(x: 9000, y: 7000))
        let frame = video(of: elsewhere, rect: elsewhere.extent, size: CGSize(width: 960, height: 540))
        let match = try XCTUnwrap(StillMatch.find(in: still, reference: frame, context: context))
        XCTAssertLessThan(match.score, StillMatch.minimumScore)
    }

    func testAMatchedStillIsUsedAtAnySize() throws {
        let still = scene(width: 2400, height: 1800)
        let encoded = try XCTUnwrap(StillProcessor.encode(still, context: context))
        let shown = CGRect(x: 0, y: 225, width: 2400, height: 1350)
        let small = video(of: still, rect: shown, size: CGSize(width: 960, height: 540))
        let used = StillProcessor.matchedImage(fromPhotoData: encoded.data, reference: small, lensZoom: 1, mirrored: false,
                                               effect: .none, ratio: .full, zoom: 1, context: context)
        let image = try XCTUnwrap(used.image, used.note)
        XCTAssertEqual(image.extent.width, 2400, accuracy: 2400 * 0.06)
        XCTAssertEqual(image.extent.width / image.extent.height, 16.0 / 9, accuracy: 0.03)
        XCTAssertEqual(used.whole?.width ?? 0, image.extent.width, accuracy: 1)

        // A live picture as large as the matched part: the photo is still the shot, being cleaner than video.
        let large = video(of: still, rect: shown, size: CGSize(width: 2400, height: 1350))
        let same = StillProcessor.matchedImage(fromPhotoData: encoded.data, reference: large, lensZoom: 1, mirrored: false,
                                               effect: .none, ratio: .full, zoom: 1, context: context)
        XCTAssertNotNil(same.image, same.note)
    }

    func testAStillTheCameraEnlargedIsShrunkToItsDetail() throws {
        // The camera zoomed twice: its video and its photo both show the middle half, the photo enlarged to
        // full size. Saved, it has the size of the detail it holds, half the width.
        let scene = scene(width: 2400, height: 1350)
        let middle = CGRect(x: 600, y: 337.5, width: 1200, height: 675)
        let enlarged = video(of: scene, rect: middle, size: CGSize(width: 2400, height: 1350))
        let frame = video(of: scene, rect: middle, size: CGSize(width: 960, height: 540))
        let encoded = try XCTUnwrap(StillProcessor.encode(enlarged, context: context))
        let used = StillProcessor.matchedImage(fromPhotoData: encoded.data, reference: frame, lensZoom: 2, mirrored: false,
                                               effect: .none, ratio: .full, zoom: 1, context: context)
        let image = try XCTUnwrap(used.image, used.note)
        XCTAssertEqual(image.extent.width, 1200, accuracy: 1200 * 0.06, used.note)
        XCTAssertEqual(image.extent.width / image.extent.height, 16.0 / 9, accuracy: 0.03)

        // The same photo taken without the zoom: the middle half is cut out, already at its detail.
        let whole = scene
        let unzoomed = try XCTUnwrap(StillProcessor.encode(whole, context: context))
        let cut = StillProcessor.matchedImage(fromPhotoData: unzoomed.data, reference: frame, lensZoom: 2, mirrored: false,
                                              effect: .none, ratio: .full, zoom: 1, context: context)
        let cutImage = try XCTUnwrap(cut.image, cut.note)
        XCTAssertEqual(cutImage.extent.width, 1200, accuracy: 1200 * 0.06, cut.note)
    }

    func testGreyLevelsStartAtTheTopRow() throws {
        let white = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 50, width: 80, height: 50))
        let black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 80, height: 50))
        let picture = white.composited(over: black)
        let grey = try XCTUnwrap(StillMatch.grey(picture, width: 8, height: 10, topFirst: StillMatch.rendersTopRowFirst(context: context), context: context))
        XCTAssertGreaterThan(grey.level(x: 4, y: 0), 0.9)
        XCTAssertLessThan(grey.level(x: 4, y: 9), 0.1)
    }

    func testRectanglesStayInside() {
        let outer = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(CGRect(x: -10, y: 95, width: 20, height: 20).moved(inside: outer), CGRect(x: 0, y: 80, width: 20, height: 20))
        XCTAssertNil(CGRect(x: 0, y: 0, width: 120, height: 20).moved(inside: outer))
        XCTAssertEqual(CGRect.centred(aspect: 16.0 / 9, in: CGRect(x: 0, y: 0, width: 160, height: 120)), CGRect(x: 0, y: 15, width: 160, height: 90))
    }
}

final class ShotSizesTests: XCTestCase {
    private let live = CGSize(width: 1920, height: 1080)
    private let phone = CGSize(width: 3972, height: 2234)

    func testAnIPhonePhotoAtOneTimes() {
        let sizes = ShotSizes(kind: .photo, liveWhole: live, ratio: .full, fullSize: .on(whole: phone, known: true))
        XCTAssertEqual(sizes.live, live)
        XCTAssertEqual(sizes.shot, phone)
        XCTAssertTrue(sizes.fromCamera)
        XCTAssertEqual(sizes.liveText, "Live 2.1 MP")
        XCTAssertEqual(sizes.shotText, "Photo 8.9 MP")
        XCTAssertNil(sizes.reason)
    }

    func testZoomingTwiceKeepsAQuarterOfTheDetail() {
        let sizes = ShotSizes(kind: .photo, liveWhole: live, ratio: .full, lensZoom: 2, fullSize: .on(whole: phone, known: true))
        XCTAssertEqual(sizes.shot, CGSize(width: 1986, height: 1117))
        XCTAssertEqual(sizes.shotText, "Photo 2.2 MP")
        XCTAssertTrue(sizes.help.contains("2 times narrower"), sizes.help)
        let three = ShotSizes(kind: .photo, liveWhole: live, ratio: .full, lensZoom: 3, fullSize: .on(whole: phone, known: true))
        XCTAssertEqual(three.shotText, "Photo 1.0 MP")
    }

    func testTheShapeIsCutFromThePhoto() {
        let sizes = ShotSizes(kind: .photo, liveWhole: live, ratio: .square, fullSize: .on(whole: phone, known: true))
        XCTAssertEqual(sizes.live, CGSize(width: 1080, height: 1080))
        XCTAssertEqual(sizes.shot.height, 2234, accuracy: 2)
        XCTAssertEqual(sizes.shot.width, sizes.shot.height, accuracy: 2)
    }

    func testVideoEffectsMakeThePhotoAFrameWithoutANote() {
        let sizes = ShotSizes(kind: .photo, liveWhole: live, ratio: .full, fullSize: .videoEffects(["Portrait", "Studio Light"]))
        XCTAssertEqual(sizes.shot, live)
        XCTAssertFalse(sizes.fromCamera)
        // The label shows the effects themselves, so the note does not repeat them.
        XCTAssertNil(sizes.note)
        XCTAssertTrue(sizes.help.contains("because Portrait and Studio Light are on"), sizes.help)
    }

    func testOtherReasonsAreNoted() {
        let sizes = ShotSizes(kind: .photo, liveWhole: live, ratio: .full, fullSize: .off("Larger Stills is off in Settings"))
        XCTAssertEqual(sizes.note, "Larger Stills is off in Settings")
        XCTAssertTrue(sizes.help.contains("because Larger Stills is off in Settings"), sizes.help)
    }

    func testList() {
        XCTAssertEqual(ShotSizes.list(["Portrait"]), "Portrait")
        XCTAssertEqual(ShotSizes.list(["Portrait", "Studio Light"]), "Portrait and Studio Light")
        XCTAssertEqual(ShotSizes.list(["Center Stage", "Portrait", "Studio Light"]), "Center Stage, Portrait and Studio Light")
    }

    func testACameraWithNoFullSizePhotoGivesNoReason() {
        let sizes = ShotSizes(kind: .photo, liveWhole: live, ratio: .full, fullSize: .off(nil))
        XCTAssertEqual(sizes.shotText, "Photo 2.1 MP")
        XCTAssertNil(sizes.reason)
    }

    func testBurstsStripsAndVideosUseTheLiveVideo() {
        let burst = ShotSizes(kind: .burst(3), liveWhole: live, ratio: .full, fullSize: .on(whole: phone, known: true))
        XCTAssertEqual(burst.shot, live)
        XCTAssertEqual(burst.shotText, "Burst 2.1 MP each")
        XCTAssertEqual(burst.reason, "bursts use the live video")

        let video = ShotSizes(kind: .video, liveWhole: live, ratio: .full, fullSize: .on(whole: phone, known: true))
        XCTAssertEqual(video.shotText, "Video 1920×1080")

        let strip = ShotSizes(kind: .strip, liveWhole: live, ratio: .full, fullSize: .on(whole: phone, known: true), stripLayout: .grid)
        XCTAssertEqual(strip.shot, StillProcessor.sheetSize(layout: .grid, shotAspect: 16.0 / 9))
        XCTAssertFalse(strip.fromCamera)
    }

    func testBeforeTheFirstPhotoTheSizeIsAGuess() {
        XCTAssertEqual(ShotSizes.phoneEstimate(liveAspect: 16.0 / 9), phone)
        let sizes = ShotSizes(kind: .photo, liveWhole: live, ratio: .full, fullSize: .on(whole: ShotSizes.phoneEstimate(liveAspect: 16.0 / 9), known: false))
        XCTAssertEqual(sizes.shotText, "Photo about 8.9 MP")
        XCTAssertTrue(sizes.isEstimate)
    }

    func testBoothsOwnZoomIsNoted() {
        let sizes = ShotSizes(kind: .photo, liveWhole: live, ratio: .full, enlargement: 2, fullSize: .off(nil))
        XCTAssertEqual(sizes.note, "enlarged 2× by Booth")
    }
}

final class PictureSettingsTests: XCTestCase {
    func testTheLensAndItsZoom() {
        XCTAssertEqual(PictureSettings(lens: .main(zoom: 1), isPhone: true).items, ["Main 1×"])
        XCTAssertEqual(PictureSettings(lens: .main(zoom: 2), isPhone: true).items, ["Main 2×"])
        XCTAssertEqual(PictureSettings(lens: .ultraWide(zoom: 0.5), isPhone: true).items, ["Ultra Wide 0.5×"])
        XCTAssertEqual(PictureSettings(lens: .unknown).items, [])
        XCTAssertTrue(PictureSettings(lens: .main(zoom: 2), isPhone: true).help.contains("2 times narrower"))
    }

    func testCenterStageOnAPhoneIsTheUltraWide() {
        let effects = SystemEffects(centerStageSupported: true, centerStage: true)
        XCTAssertEqual(PictureSettings(lens: .unknown, effects: effects, isPhone: true).items, ["Ultra Wide", "Center Stage"])
        XCTAssertEqual(PictureSettings(lens: .unknown, effects: effects, isPhone: false).items, ["Center Stage"])
    }

    func testEffectsWithTheirSliders() {
        let effects = SystemEffects(portrait: true, portraitAperture: 2.8, studioLight: true, studioLightIntensity: 0.5,
                                    background: true, edgeLight: true)
        XCTAssertEqual(PictureSettings(lens: .main(zoom: 1), effects: effects, isPhone: true).items,
                       ["Main 1×", "Portrait f/2.8", "Studio Light 50%", "Background", "Edge Light"])
    }

    func testEffectsWithoutTheirSliders() {
        let effects = SystemEffects(portrait: true, studioLight: true)
        XCTAssertEqual(PictureSettings(effects: effects).items, ["Portrait", "Studio Light"])
    }

    func testWhichEffectsOnlyChangeTheVideo() {
        XCTAssertEqual(SystemEffects(edgeLight: true).videoOnlyEffects, [])
        XCTAssertFalse(SystemEffects(edgeLight: true).anyActive)
        XCTAssertEqual(SystemEffects(centerStageActive: true, portrait: true, background: true).videoOnlyEffects,
                       ["Center Stage", "Portrait", "Background"])
    }

    func testMegapixels() {
        XCTAssertEqual(ShotSizes.megapixels(CGSize(width: 4032, height: 3024)), "12 MP")
        XCTAssertEqual(ShotSizes.megapixels(CGSize(width: 1344, height: 756)), "1.0 MP")
    }
}

final class ShotNoteTests: XCTestCase {
    func testTheCommentReadsBack() {
        let note = ShotNote(source: .fullSize, settings: ["Main 1×", "Portrait f/3"])
        XCTAssertEqual(note.comment, "Booth | Full-size photo | Main 1x | Portrait f/3")
        XCTAssertTrue(note.comment.allSatisfy(\.isASCII))
        XCTAssertEqual(ShotNote(comment: note.comment), note)
        XCTAssertEqual(ShotNote(comment: "Booth | Video frame"), ShotNote(source: .videoFrame))
        XCTAssertNil(ShotNote(comment: "Shot on a phone"))
        XCTAssertNil(ShotNote(comment: "Booth | Something new"))
    }

    func testTheNoteJoinsTheOtherMetadata() {
        let exif = kCGImagePropertyExifDictionary as String
        let properties: [String: Any] = [exif: [kCGImagePropertyExifLensModel as String: "back camera"]]
        let result = ShotNote.properties(properties, adding: ShotNote(source: .videoFrame))
        let merged = result[exif] as? [String: Any]
        XCTAssertEqual(merged?[kCGImagePropertyExifLensModel as String] as? String, "back camera")
        XCTAssertEqual(ShotNote.read(from: result), ShotNote(source: .videoFrame))
        XCTAssertEqual(ShotNote.properties(properties, adding: nil).count, 1)
    }

    func testAnEncodedPhotoCarriesItsNote() throws {
        let note = ShotNote(source: .fullSize, settings: ["Ultra Wide 0.5×", "Studio Light 50%"])
        let image = CIImage(color: CIColor(red: 0.4, green: 0.5, blue: 0.6)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 48))
        let encoded = try XCTUnwrap(StillProcessor.encode(image, context: CIContext(), note: note))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(encoded.data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertEqual(ShotNote.read(from: properties), note)
    }

    func testAnEncodedSheetCarriesItsNote() throws {
        let note = ShotNote(source: .videoFrames, settings: ["Main 1×"])
        let context = CIContext()
        let bitmap = try XCTUnwrap(context.createCGImage(CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 40, height: 40)),
                                                         from: CGRect(x: 0, y: 0, width: 40, height: 40)))
        let encoded = try XCTUnwrap(StillProcessor.encode(bitmap, note: note))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(encoded.data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertEqual(ShotNote.read(from: properties), note)
    }

    func testDetailsText() {
        let full = ShotDetails(pixels: CGSize(width: 3972, height: 2234), note: ShotNote(source: .fullSize, settings: ["Main 1×"]))
        XCTAssertEqual(full.title, "Photo 8.9 MP")
        XCTAssertEqual(full.sourceText, "Full-size photo")
        XCTAssertTrue(full.help.contains("3972 × 2234 pixels"), full.help)
        XCTAssertTrue(full.help.contains("Taken with Main 1×."), full.help)
        XCTAssertEqual(ShotDetails(pixels: CGSize(width: 1200, height: 3600), note: ShotNote(source: .videoFrames)).title, "Strip 4.3 MP")
        XCTAssertEqual(ShotDetails(isVideo: true, pixels: CGSize(width: 1920, height: 1080)).title, "Video 1920×1080")
        let old = ShotDetails(pixels: CGSize(width: 1920, height: 1080))
        XCTAssertNil(old.sourceText)
        XCTAssertTrue(old.help.contains("did not note"), old.help)
    }
}

final class PhotoCoachTests: XCTestCase {
    /// A well lit, straight-on face, framed with the eyes a third of the way down.
    private func goodReading() -> PhotoCoach.Reading {
        PhotoCoach.Reading(
            faceBox: CGRect(x: 0.38, y: 0.22, width: 0.24, height: 0.30),
            eyeLine: 0.35,
            roll: 2, yaw: 3, pitch: 0,
            faceBrightness: 0.55, leftBrightness: 0.55, rightBrightness: 0.53,
            backgroundBrightness: 0.6,
            clipped: 0
        )
    }

    private func verdict(_ change: (inout PhotoCoach.Reading) -> Void) -> PhotoCoach.Verdict {
        var reading = goodReading()
        change(&reading)
        return PhotoCoach.verdict(for: reading)
    }

    func testAGoodShotHasNoTipsAndGoodGrades() {
        let verdict = PhotoCoach.verdict(for: goodReading())
        XCTAssertNil(verdict.first)
        for area in PhotoCoach.Area.allCases {
            XCTAssertEqual(verdict.grades[area], .good, "\(area)")
        }
    }

    func testEachProblemGivesItsTip() {
        XCTAssertEqual(verdict { $0.backgroundBrightness = 0.85; $0.faceBrightness = 0.4 }.first, .backlit)
        XCTAssertEqual(verdict { $0.faceBrightness = 0.15; $0.leftBrightness = 0.15; $0.rightBrightness = 0.15; $0.backgroundBrightness = 0.2 }.first, .tooDark)
        // A dark face against a bright room is backlight, the cause.
        XCTAssertEqual(verdict { $0.faceBrightness = 0.15; $0.leftBrightness = 0.15; $0.rightBrightness = 0.15 }.first, .backlit)
        XCTAssertEqual(verdict { $0.faceBrightness = 0.9 }.first, .washedOut)
        XCTAssertEqual(verdict { $0.clipped = 0.3 }.first, .washedOut)
        XCTAssertEqual(verdict { $0.leftBrightness = 0.65; $0.rightBrightness = 0.4 }.first, .unevenLight)
        XCTAssertEqual(verdict { $0.pitch = -20 }.first, .cameraBelow)
        XCTAssertEqual(verdict { $0.pitch = 30 }.first, .lookingDown)
        XCTAssertEqual(verdict { $0.yaw = -35 }.first, .turnedAway)
        XCTAssertEqual(verdict { $0.roll = 25 }.first, .headTilted)
        XCTAssertEqual(verdict { $0.eyeLine = 0.1 }.first, .headAtTop)
        XCTAssertEqual(verdict { $0.faceBox.size.height = 0.7 }.first, .tooClose)
        XCTAssertEqual(verdict { $0.faceBox.size.height = 0.08 }.first, .tooFar)
        XCTAssertEqual(verdict { $0.eyeLine = 0.62 }.first, .tooMuchHeadroom)
        XCTAssertEqual(verdict { $0.faceBox.origin.x = 0.02 }.first, .offCenter)
        XCTAssertEqual(verdict { $0.otherFaces = [CGRect(x: 0, y: 0.3, width: 0.1, height: 0.2)] }.first, .someoneCutOff)
    }

    func testEveryTipCanBeGivenAndHasWords() {
        // Every tip in the list is reached by one of the problems above, and says something.
        for tip in PhotoCoach.Tip.allCases {
            XCTAssertFalse(tip.message.isEmpty, "\(tip)")
            XCTAssertTrue(tip.message.hasSuffix("."), "\(tip)")
        }
    }

    func testADimFaceIsDarkOnlyInADimRoom() {
        // Dark skin in good light reads dim: the room around it says the light is fine.
        XCTAssertNil(verdict { $0.faceBrightness = 0.3; $0.leftBrightness = 0.3; $0.rightBrightness = 0.3; $0.backgroundBrightness = 0.5 }.first)
        XCTAssertEqual(verdict { $0.faceBrightness = 0.3; $0.leftBrightness = 0.3; $0.rightBrightness = 0.3; $0.backgroundBrightness = 0.3 }.first, .tooDark)
    }

    func testLightIsSaidBeforeAngleAndAngleBeforeFraming() {
        let verdict = verdict {
            $0.faceBox.origin.x = 0.02
            $0.roll = 30
            $0.backgroundBrightness = 0.85
            $0.faceBrightness = 0.4
        }
        XCTAssertEqual(verdict.tips, [.backlit, .headTilted, .offCenter])
        XCTAssertEqual(verdict.grades[.light], .poor)
        XCTAssertEqual(verdict.grades[.angle], .fair)
        XCTAssertEqual(verdict.grades[.framing], .fair)
    }

    func testBacklightIsNotAlsoCalledDarkOrUneven() {
        let tips = verdict {
            $0.backgroundBrightness = 0.9
            $0.faceBrightness = 0.15
            $0.leftBrightness = 0.2
            $0.rightBrightness = 0.1
        }.tips
        XCTAssertEqual(tips.first, .backlit)
        XCTAssertFalse(tips.contains(.tooDark))
    }

    func testADarkFaceIsNotAlsoCalledUneven() {
        let tips = verdict { $0.faceBrightness = 0.1; $0.leftBrightness = 0.15; $0.rightBrightness = 0.05; $0.backgroundBrightness = 0.2 }.tips
        XCTAssertEqual(tips, [.tooDark])
    }

    func testOnlyOneSizeTipAtATime() {
        let close = verdict { $0.faceBox.size.height = 0.7; $0.eyeLine = 0.6 }.tips
        XCTAssertTrue(close.contains(.tooClose))
        XCTAssertFalse(close.contains(.tooMuchHeadroom))
        let far = verdict { $0.faceBox.size.height = 0.08; $0.eyeLine = 0.6 }.tips
        XCTAssertTrue(far.contains(.tooFar))
        XCTAssertFalse(far.contains(.tooMuchHeadroom))
    }

    func testMissingAnglesAndEyesAreNotJudged() {
        let verdict = verdict { $0.roll = nil; $0.yaw = nil; $0.pitch = nil; $0.eyeLine = nil }
        XCTAssertNil(verdict.first)
    }

    func testTheSmootherEvensOutOneOddFrame() {
        var smoother = PhotoCoach.Smoother()
        let good = goodReading()
        XCTAssertEqual(smoother.add(good, at: 0), good)
        var odd = good
        odd.roll = 30
        let average = smoother.add(odd, at: 0.25)
        XCTAssertNotNil(average)
        XCTAssertLessThan(average!.roll!, PhotoCoach.Limits.tilted)
        XCTAssertGreaterThan(average!.roll!, good.roll!)
    }

    func testTheSmootherForgetsAFaceThatIsGone() {
        var smoother = PhotoCoach.Smoother()
        _ = smoother.add(goodReading(), at: 0)
        // Missing for a moment: the last average stays.
        XCTAssertNotNil(smoother.add(nil, at: 0.5))
        // Missing for longer: there is no face.
        XCTAssertNil(smoother.add(nil, at: 1.5))
        // A new face starts a new average, not mixed with the old one.
        var other = goodReading()
        other.faceBrightness = 0.3
        XCTAssertEqual(smoother.add(other, at: 2)?.faceBrightness, 0.3)
    }

    func testTheHolderShowsTheFirstTipAtOnce() {
        var holder = PhotoCoach.TipHolder()
        XCTAssertEqual(holder.update(.backlit, at: 0), .backlit)
    }

    func testTheHolderWaitsForANewTipToSettle() {
        var holder = PhotoCoach.TipHolder()
        _ = holder.update(.backlit, at: 0)
        // A different tip for a moment does not replace the shown one.
        XCTAssertEqual(holder.update(.headTilted, at: 2.2), .backlit)
        XCTAssertEqual(holder.update(.backlit, at: 2.4), .backlit)
        XCTAssertEqual(holder.update(.headTilted, at: 2.6), .backlit)
        // Held long enough, it does.
        XCTAssertEqual(holder.update(.headTilted, at: 3.5), .headTilted)
    }

    func testTheHolderKeepsATipUpLongEnoughToRead() {
        var holder = PhotoCoach.TipHolder()
        _ = holder.update(.backlit, at: 0)
        // Fixed at once and steady: still shown until the hold is over.
        XCTAssertEqual(holder.update(nil, at: 0.25), .backlit)
        XCTAssertEqual(holder.update(nil, at: 1.2), .backlit)
        XCTAssertNil(holder.update(nil, at: 2.1))
    }

    func testTheHolderStartsOverAfterAReset() {
        var holder = PhotoCoach.TipHolder()
        _ = holder.update(.backlit, at: 0)
        holder.reset()
        XCTAssertEqual(holder.update(.tooFar, at: 0.1), .tooFar)
    }

    func testPoseIdeasGoRoundInOrder() {
        XCTAssertEqual(PhotoCoach.poseIdea(after: nil), 0)
        XCTAssertEqual(PhotoCoach.poseIdea(after: 0), 1)
        XCTAssertEqual(PhotoCoach.poseIdea(after: PhotoCoach.poseIdeas.count - 1), 0)
        XCTAssertEqual(Set(PhotoCoach.poseIdeas).count, PhotoCoach.poseIdeas.count)
    }
}
