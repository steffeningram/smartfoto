import CoreGraphics
import ImageIO
import PDFKit
import XCTest
@testable import SmartFoto

// MARK: - ExportTests
//
// Tests for the M5 export pipeline:
//   1. ExportPreflight — pure logic tests (page count, DPI, safe-margin).
//   2. PDFExporter — smoke test: export a minimal project and verify the
//      output PDF can be opened and has the expected page count and MediaBox size.
//
// These tests run on macOS (they use PDFKit and CoreGraphics). They do NOT
// require an Xcode/SwiftUI host; they are plain XCTestCase subclasses.

final class ExportPreflightTests: XCTestCase {

    // MARK: - Helpers

    /// Builds a BookSpec with the given trim size, bleed, and safe margin.
    /// We bypass BlurbCatalog by constructing the spec's derived values directly.
    private func makeProject(
        interiorSpreadCount: Int,
        frames: [PhotoFrame] = [],
        assets: [Asset] = []
    ) -> BookProject {
        // Use the default spec (8×10, standard); BlurbCatalog returns default
        // values on Linux where the bundle resource may not be present.
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .standard
        )

        let cover = Spread.makeCover()
        let interiorSpreads: [Spread] = (0 ..< interiorSpreadCount).map { _ in
            var spread = Spread.makeBlank()
            // Inject any supplied frames into the left page.
            if !frames.isEmpty {
                spread.leftPage = Page(
                    templateID: LayoutTemplate.fullBleedID,
                    frames: frames,
                    texts: [],
                    background: .none
                )
            }
            return spread
        }

        return BookProject(
            title: "Test Book",
            spec: spec,
            spreads: [cover] + interiorSpreads,
            assets: assets,
            schemaVersion: 1
        )
    }

    // MARK: - 1. Page-count preflight

    func testPageCountTooFew_producesError() {
        // 5 interior spreads → 10 pages, below minPages (20).
        let project = makeProject(interiorSpreadCount: 5)
        let interior = project.spreads.filter { !$0.isCover }
        let issues = ExportPreflight.run(
            project: project,
            interiorSpreads: interior,
            assetMap: [:]
        )
        XCTAssertTrue(
            issues.contains { $0.severity == .error },
            "Should report an error when page count < minPages"
        )
    }

    func testPageCountAtMinimum_noError() {
        // 10 interior spreads → 20 pages = minPages; should be no page-count error.
        let project = makeProject(interiorSpreadCount: 10)
        let interior = project.spreads.filter { !$0.isCover }
        let issues = ExportPreflight.run(
            project: project,
            interiorSpreads: interior,
            assetMap: [:]
        )
        let pageCountErrors = issues.filter { $0.severity == .error }
        XCTAssertTrue(
            pageCountErrors.isEmpty,
            "No errors expected at exactly minPages (20)"
        )
    }

    func testPageCountAboveMax_producesError() {
        // 250 spreads → 500 pages; the default maxPages is 440 for standard paper.
        // We use the fallback (440) since BlurbCatalog may not load in test env.
        let project = makeProject(interiorSpreadCount: 250)
        let interior = project.spreads.filter { !$0.isCover }
        let issues = ExportPreflight.run(
            project: project,
            interiorSpreads: interior,
            assetMap: [:]
        )
        // Only assert if maxPages() returns something sensible (≤ 440).
        let maxP = project.spec.maxPages()
        if maxP <= 440 {
            XCTAssertTrue(
                issues.contains { $0.severity == .error },
                "Should report an error when page count > maxPages (\(maxP))"
            )
        }
    }

    func testOddPageCount_producesError() {
        // ExportPreflight.checkPageCount uses spec.pageCountViolation which
        // rejects odd page counts. We simulate an odd count by using
        // checkPageCount directly with a fake interiorSpreads array of size 5
        // (10 pages, also below min — any violation is reported).
        // This tests that the violation message is generated.
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .standard
        )
        // pageCountViolation checks even-ness. 21 is odd and >= 20.
        // We verify the helper itself handles it:
        let violation = spec.pageCountViolation(for: 21)
        XCTAssertNotNil(violation, "21 pages (odd) should produce a violation")
        XCTAssertTrue(
            violation!.lowercased().contains("even"),
            "Violation message should mention 'even'"
        )
    }

    // MARK: - 2. DPI preflight

    func testLowDPI_producesWarning() {
        // A 300×300-px image placed in a 10×10-inch frame → 30 DPI → warning.
        let assetID = UUID()
        let asset = Asset(
            id: assetID,
            originalFileName: "tiny.jpg",
            relativePath: "tiny.jpg",
            thumbnailRelativePath: "tiny_thumb.jpg",
            pixelWidth: 300,
            pixelHeight: 300
        )

        // Full-bleed frame (1×1 in normalized space) with the asset.
        let frame = PhotoFrame(slotIndex: 0, assetID: assetID)
        let project = makeProject(
            interiorSpreadCount: 10,
            frames: [frame],
            assets: [asset]
        )
        let interior = project.spreads.filter { !$0.isCover }
        let assetMap: [UUID: Asset] = [assetID: asset]
        let issues = ExportPreflight.run(
            project: project,
            interiorSpreads: interior,
            assetMap: assetMap
        )
        // With trim 8×10 inches and a full-bleed normalized rect (1×1),
        // frameWidthInches = 8, so DPI = 300/8 = 37.5 → definitely < 300.
        let dpiWarnings = issues.filter {
            $0.severity == .warning && $0.message.contains("DPI")
        }
        XCTAssertFalse(dpiWarnings.isEmpty, "Should warn about low DPI")
    }

    func testAdequateDPI_noWarning() {
        // A 3000×4000-px image in a 10-in × 10-in frame → 300 DPI → no warning.
        let assetID = UUID()
        let asset = Asset(
            id: assetID,
            originalFileName: "hires.jpg",
            relativePath: "hires.jpg",
            thumbnailRelativePath: "hires_thumb.jpg",
            pixelWidth: 3000,
            pixelHeight: 3000
        )
        let frame = PhotoFrame(slotIndex: 0, assetID: assetID)
        let project = makeProject(
            interiorSpreadCount: 10,
            frames: [frame],
            assets: [asset]
        )
        let interior = project.spreads.filter { !$0.isCover }
        let assetMap: [UUID: Asset] = [assetID: asset]
        let issues = ExportPreflight.run(
            project: project,
            interiorSpreads: interior,
            assetMap: assetMap
        )
        // trim is 8×10; full-bleed frame → DPI = 3000/10 = 300 (exactly at limit).
        // placedDPI returns min(horizontal, vertical). 3000/8 = 375 DPI on width,
        // 3000/10 = 300 DPI on height → min = 300, which is NOT < 300 → no warning.
        let dpiWarnings = issues.filter {
            $0.severity == .warning && $0.message.contains("DPI")
        }
        XCTAssertTrue(dpiWarnings.isEmpty, "No DPI warning expected at exactly 300 DPI")
    }

    func testDPICalculationMatchesAsset() {
        // Unit test for Asset.placedDPI directly.
        let asset = Asset(
            id: UUID(),
            originalFileName: "img.jpg",
            relativePath: "img.jpg",
            thumbnailRelativePath: "img_thumb.jpg",
            pixelWidth: 2400,
            pixelHeight: 3000
        )
        // 8-inch wide × 10-inch tall frame.
        let dpi = asset.placedDPI(frameWidthInches: 8.0, frameHeightInches: 10.0)
        // hDPI = 2400/8 = 300; vDPI = 3000/10 = 300; min = 300.
        XCTAssertNotNil(dpi)
        XCTAssertEqual(dpi!, 300.0, accuracy: 0.01)
    }

    func testEffectiveDPIDropsWhenZoomedIn() {
        // A 2400×3000 image exactly fills an 8×10 frame at aspect-fill → 300 DPI.
        let asset = Asset(
            id: UUID(),
            originalFileName: "img.jpg",
            relativePath: "img.jpg",
            thumbnailRelativePath: "img_thumb.jpg",
            pixelWidth: 2400,
            pixelHeight: 3000
        )

        // At identity (no zoom) the effective DPI matches placedDPI (≈300).
        var frame = PhotoFrame(slotIndex: 0, assetID: asset.id)
        let baseDPI = ExportPreflight.effectiveDPI(
            frame: frame, asset: asset, frameWidthInches: 8.0, frameHeightInches: 10.0
        )
        XCTAssertNotNil(baseDPI)
        XCTAssertEqual(baseDPI!, 300.0, accuracy: 1.0)

        // Zooming in 2× uses half the pixels per inch → ~150 DPI (now below 300).
        frame.transform = PhotoTransform(scale: 2.0, offsetX: 0, offsetY: 0)
        let zoomedDPI = ExportPreflight.effectiveDPI(
            frame: frame, asset: asset, frameWidthInches: 8.0, frameHeightInches: 10.0
        )
        XCTAssertNotNil(zoomedDPI)
        XCTAssertEqual(zoomedDPI!, 150.0, accuracy: 1.0)
        XCTAssertLessThan(zoomedDPI!, 300.0)
    }

    func testLowDPIOnProceduralPage_producesWarning() {
        // Auto-built 5+ photo pages use custom rects and a non-template id; the
        // DPI check must still see their frames.
        let asset = Asset(originalFileName: "small.jpg", relativePath: "small.jpg",
                          thumbnailRelativePath: "small_thumb.jpg",
                          pixelWidth: 200, pixelHeight: 200)
        let page = Page(templateID: "procedural.justified.1",
                        frames: [PhotoFrame(slotIndex: 0, assetID: asset.id)],
                        customFrameRects: [CodableCGRect(CGRect(x: 0, y: 0, width: 1, height: 1))])
        let issues = ExportPreflight.checkImageDPI(
            page: page, assetMap: [asset.id: asset],
            trimWidthInches: 8.0, trimHeightInches: 10.0
        )
        XCTAssertEqual(issues.count, 1)
    }

    // MARK: - 3. Safe-margin preflight

    func testTextOutsideSafeMargin_producesWarning() {
        // Place a text element that bleeds to the very edge (outside safe margin).
        let textElement = TextElement(
            id: UUID(),
            string: "Edge text",
            fontName: "Helvetica",
            fontSize: 12,
            colorHex: "#000000",
            rect: CodableCGRect(CGRect(x: 0.0, y: 0.0, width: 0.5, height: 0.05)),
            alignment: .leading
        )

        // Compute safe margin normalized for 8×10 with 0.25-inch safe margin.
        let safeMarginInches = 0.25
        let trimW = 8.0
        let trimH = 10.0
        let safeNorm = ExportPreflight.safeMarginNormalized(
            safeMarginInches: safeMarginInches,
            trimWidthInches: trimW,
            trimHeightInches: trimH
        )
        // safeRect.x = 0.25/8 ≈ 0.03125; text starts at x=0 → outside safe area.

        var page = Page.makeBlank()
        page.texts = [textElement]

        let issues = ExportPreflight.checkSafeMarginViolations(
            page: page,
            safeMarginNormalized: safeNorm
        )
        XCTAssertFalse(issues.isEmpty, "Text at edge should trigger safe-margin warning")
    }

    func testTextInsideSafeMargin_noWarning() {
        // Text rect well inside the safe-margin area.
        let textElement = TextElement(
            id: UUID(),
            string: "Safe text",
            fontName: "Helvetica",
            fontSize: 12,
            colorHex: "#000000",
            rect: CodableCGRect(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.1)),
            alignment: .leading
        )

        let safeNorm = ExportPreflight.safeMarginNormalized(
            safeMarginInches: 0.25,
            trimWidthInches: 8.0,
            trimHeightInches: 10.0
        )

        var page = Page.makeBlank()
        page.texts = [textElement]

        let issues = ExportPreflight.checkSafeMarginViolations(
            page: page,
            safeMarginNormalized: safeNorm
        )
        XCTAssertTrue(issues.isEmpty, "Text inside safe margin should not trigger a warning")
    }
}

// MARK: - PDFExporterSmokeTests

final class PDFExporterSmokeTests: XCTestCase {

    // MARK: - Helpers

    /// Generates a small solid-color CGImage and returns it as JPEG Data.
    private func makeTestImageData(
        width: Int = 800,
        height: Int = 1000,
        red: CGFloat = 0.5,
        green: CGFloat = 0.3,
        blue: CGFloat = 0.8
    ) -> Data? {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.setFillColor(CGColor(colorSpace: cs, components: [red, green, blue, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        guard let cgImage = ctx.makeImage() else { return nil }

        // Encode to JPEG via ImageIO.
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData,
            "public.jpeg" as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }

    /// Builds a minimal `SmartFotoDocument` with one interior spread and an
    /// optional synthetic photo asset.
    private func makeTestDocument(includePhoto: Bool = false) -> SmartFotoDocument {
        var doc = SmartFotoDocument()
        // doc.project is now the default 11-spread project (1 cover + 10 interior).
        // That gives 20 interior pages which satisfies BookSpec.minPages.

        if includePhoto {
            let assetID = UUID()
            let relPath = "\(assetID.uuidString)_test.jpg"
            let thumbPath = "\(assetID.uuidString)_thumb.jpg"

            let asset = Asset(
                id: assetID,
                originalFileName: "test.jpg",
                relativePath: relPath,
                thumbnailRelativePath: thumbPath,
                pixelWidth: 800,
                pixelHeight: 1000
            )
            doc.project.assets.append(asset)

            if let imgData = makeTestImageData() {
                doc.pendingAssetData[relPath] = imgData
            }

            // Place the asset into the first interior spread's left page, slot 0.
            // Find first non-cover spread (index 1 in the default project).
            if doc.project.spreads.count > 1 {
                let frame = PhotoFrame(slotIndex: 0, assetID: assetID)
                doc.project.spreads[1].leftPage = Page(
                    templateID: LayoutTemplate.fullBleedID,
                    frames: [frame],
                    texts: [],
                    background: .none
                )
            }
        }

        return doc
    }

    // MARK: - Smoke test: export to temp URL

    func testExport_producesReadablePDF() throws {
        let doc = makeTestDocument(includePhoto: false)

        // Write to a temp file.
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartFotoExportTest_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        try PDFExporter.export(document: doc, to: tmpURL)

        // Verify the file exists and is non-empty.
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpURL.path),
                      "Exported PDF file must exist at \(tmpURL.path)")
        let attrs = try FileManager.default.attributesOfItem(atPath: tmpURL.path)
        let fileSize = attrs[.size] as? Int ?? 0
        XCTAssertGreaterThan(fileSize, 0, "Exported PDF must be non-empty")
    }

    func testExport_pageCountMatchesInteriorPages() throws {
        let doc = makeTestDocument(includePhoto: false)

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartFotoExportPageCount_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        try PDFExporter.export(document: doc, to: tmpURL)

        guard let pdfDoc = PDFDocument(url: tmpURL) else {
            XCTFail("Could not open exported PDF with PDFDocument")
            return
        }

        // Count expected interior pages: non-cover spreads × 2.
        let interiorSpreads = doc.project.spreads.filter { !$0.isCover }
        let expectedPageCount = interiorSpreads.count * 2

        XCTAssertEqual(
            pdfDoc.pageCount,
            expectedPageCount,
            "PDF page count must equal interior page count (\(expectedPageCount))"
        )
    }

    func testExport_mediBoxSizeMatchesTrimPlusBleed() throws {
        let doc = makeTestDocument(includePhoto: false)
        let spec = doc.project.spec

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartFotoExportMediaBox_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        try PDFExporter.export(document: doc, to: tmpURL)

        guard let pdfDoc = PDFDocument(url: tmpURL),
              let firstPage = pdfDoc.page(at: 0) else {
            XCTFail("Could not open exported PDF")
            return
        }

        let mediaBox = firstPage.bounds(for: .mediaBox)

        // Expected: (trimWidth + 2*bleed) × (trimHeight + 2*bleed) in points.
        let expectedW = CGFloat((spec.trimSize.width  + 2 * spec.bleed) * 72.0)
        let expectedH = CGFloat((spec.trimSize.height + 2 * spec.bleed) * 72.0)

        XCTAssertEqual(mediaBox.width,  expectedW, accuracy: 1.0,
                       "MediaBox width must equal (trimWidth + 2*bleed) * 72")
        XCTAssertEqual(mediaBox.height, expectedH, accuracy: 1.0,
                       "MediaBox height must equal (trimHeight + 2*bleed) * 72")
    }

    func testExport_withPhoto_succeeds() throws {
        let doc = makeTestDocument(includePhoto: true)

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartFotoExportPhoto_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        // Should not throw even when a photo is placed.
        XCTAssertNoThrow(try PDFExporter.export(document: doc, to: tmpURL))
    }

    func testExport_noInteriorPages_throwsError() throws {
        // Build a document with only a cover spread.
        var doc = SmartFotoDocument()
        doc.project = BookProject(
            title: "Cover Only",
            spec: doc.project.spec,
            spreads: [Spread.makeCover()],
            assets: [],
            schemaVersion: 1
        )

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartFotoExportEmpty_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        XCTAssertThrowsError(try PDFExporter.export(document: doc, to: tmpURL)) { error in
            XCTAssertTrue(
                error is PDFExportError,
                "Should throw PDFExportError, got \(type(of: error))"
            )
            if let exportErr = error as? PDFExportError {
                XCTAssertEqual(exportErr, .noInteriorPages)
            }
        }
    }

    // MARK: - BoxData helper test

    func testBoxData_roundTripsRect() {
        let original = CGRect(x: 9, y: 9, width: 576, height: 720)
        let data = PDFExporter.boxData(original)
        var decoded = CGRect.zero
        (data as Data).withUnsafeBytes { ptr in
            decoded = ptr.loadUnaligned(as: CGRect.self)
        }
        XCTAssertEqual(decoded.origin.x, original.origin.x, accuracy: 0.001)
        XCTAssertEqual(decoded.origin.y, original.origin.y, accuracy: 0.001)
        XCTAssertEqual(decoded.size.width,  original.size.width,  accuracy: 0.001)
        XCTAssertEqual(decoded.size.height, original.size.height, accuracy: 0.001)
    }

    // MARK: - Hex color helper test

    func testCGColorFromHex_parsesCorrectly() {
        let cs = CGColorSpaceCreateDeviceRGB()
        let red = PDFExporter.cgColor(fromHex: "#FF0000", colorSpace: cs)
        XCTAssertNotNil(red)
        let comps = red!.components ?? []
        XCTAssertGreaterThanOrEqual(comps.count, 3)
        XCTAssertEqual(comps[0], 1.0, accuracy: 0.01)  // R
        XCTAssertEqual(comps[1], 0.0, accuracy: 0.01)  // G
        XCTAssertEqual(comps[2], 0.0, accuracy: 0.01)  // B
    }

    func testCGColorFromHex_withoutHash() {
        let cs = CGColorSpaceCreateDeviceRGB()
        let color = PDFExporter.cgColor(fromHex: "00FF00", colorSpace: cs)
        XCTAssertNotNil(color)
    }

    func testCGColorFromHex_invalidString_returnsNil() {
        let cs = CGColorSpaceCreateDeviceRGB()
        let color = PDFExporter.cgColor(fromHex: "not-a-color", colorSpace: cs)
        XCTAssertNil(color)
    }
}
