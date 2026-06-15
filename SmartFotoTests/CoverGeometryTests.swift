import CoreGraphics
import PDFKit
import XCTest
@testable import SmartFoto

// MARK: - CoverGeometryTests
//
// Unit tests for CoverGeometry (pure dimension math) and a smoke test for
// PDFExporter.exportCover (single-page PDF output with correct MediaBox size).
//
// All geometry is deterministic from the spec inputs; no AppKit/SwiftUI required.

final class CoverGeometryTests: XCTestCase {

    // MARK: - Helpers

    /// Creates a minimal `BookProject` with the given spec and interior spread count.
    ///
    /// Trim dimensions are derived from `BlurbCatalog` via the `"standard-portrait-8x10"`
    /// size ID (8" × 10" nominal). For geometric formula tests use
    /// `CoverGeometry.buildLayout(trimWidthInches:trimHeightInches:spineWidthInches:coverType:)`
    /// directly so the exact input values are known.
    private func makeProject(
        coverType:  CoverType  = .softcover,
        paperType:  PaperType  = .standard,
        interiorSpreadCount: Int = 10
    ) -> BookProject {
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: coverType,
            paperType: paperType
        )
        let cover = Spread.makeCover()
        let interior = (0 ..< interiorSpreadCount).map { _ in Spread.makeBlank() }
        return BookProject(
            title: "Test Book",
            spec: spec,
            spreads: [cover] + interior,
            assets: [],
            schemaVersion: 1
        )
    }

    // MARK: - 1. Spine width grows with page count

    func testSpineWidth_growsWithPageCount() {
        let narrowSpine = CoverGeometry.spineWidthInches(
            pageCount: 20,
            paperType: .standard,
            coverType: .softcover
        )
        let wideSpine = CoverGeometry.spineWidthInches(
            pageCount: 200,
            paperType: .standard,
            coverType: .softcover
        )
        XCTAssertLessThan(narrowSpine, wideSpine,
            "Spine width must increase as page count increases")
    }

    func testSpineWidth_variesByPaperType() {
        // Standard caliper (0.0032") < layFlat caliper (0.0060")
        let standardSpine = CoverGeometry.spineWidthInches(
            pageCount: 100,
            paperType: .standard,
            coverType: .softcover
        )
        let layFlatSpine = CoverGeometry.spineWidthInches(
            pageCount: 100,
            paperType: .layFlat,
            coverType: .softcover
        )
        XCTAssertLessThan(standardSpine, layFlatSpine,
            "Lay-flat paper must produce a wider spine than standard paper")
    }

    func testSpineWidth_hardcoverAddsAllowance() {
        // Hardcover adds 0.19" board allowance; softcover adds 0.0".
        let softcoverSpine = CoverGeometry.spineWidthInches(
            pageCount: 100,
            paperType: .standard,
            coverType: .softcover
        )
        let hardcoverSpine = CoverGeometry.spineWidthInches(
            pageCount: 100,
            paperType: .standard,
            coverType: .hardcoverImageWrap
        )
        // Difference should be exactly the hardcover board allowance (≈ 0.19").
        let diff = hardcoverSpine - softcoverSpine
        XCTAssertEqual(diff, CoverCaliperConstants.hardcoverBoardAllowance, accuracy: 0.0001,
            "Hardcover spine must exceed softcover spine by the board allowance")
    }

    func testSpineWidth_minimumClamp() {
        // Even with 0 pages the result is clamped to ≥ 0.125".
        let spine = CoverGeometry.spineWidthInches(
            pageCount: 0,
            paperType: .standard,
            coverType: .softcover
        )
        XCTAssertGreaterThanOrEqual(spine, 0.125,
            "Spine width must be clamped to at least 0.125\"")
    }

    // MARK: - 2. Sheet sizes match expected formula

    /// For a softcover book: sheetWidth = 2 × trimWidth + spineWidth + 2 × bleed (0.125")
    func testSoftcoverSheetSize() {
        let trimW:  Double = 8.0
        let trimH:  Double = 10.0
        let spine:  Double = 0.5    // arbitrary test value
        let bleed:  Double = CoverCaliperConstants.softcoverBleed   // 0.125"

        let layout = CoverGeometry.buildLayout(
            trimWidthInches:  trimW,
            trimHeightInches: trimH,
            spineWidthInches: spine,
            coverType: .softcover
        )

        let expectedW = CGFloat((2 * trimW + spine + 2 * bleed) * 72.0)
        let expectedH = CGFloat((trimH + 2 * bleed) * 72.0)

        XCTAssertEqual(layout.sheetSize.width,  expectedW, accuracy: 0.5,
            "Softcover sheet width must be 2×trim + spine + 2×bleed")
        XCTAssertEqual(layout.sheetSize.height, expectedH, accuracy: 0.5,
            "Softcover sheet height must be trim + 2×bleed")
    }

    /// For an image-wrap hardcover: sheetWidth = 2 × trimWidth + spineWidth + 2 × wrap (0.75")
    func testImageWrapSheetSize() {
        let trimW:  Double = 8.0
        let trimH:  Double = 10.0
        let spine:  Double = 0.6
        let wrap:   Double = CoverCaliperConstants.imageWrapAllowance  // 0.75"

        let layout = CoverGeometry.buildLayout(
            trimWidthInches:  trimW,
            trimHeightInches: trimH,
            spineWidthInches: spine,
            coverType: .hardcoverImageWrap
        )

        let expectedW = CGFloat((2 * trimW + spine + 2 * wrap) * 72.0)
        let expectedH = CGFloat((trimH + 2 * wrap) * 72.0)

        XCTAssertEqual(layout.sheetSize.width,  expectedW, accuracy: 0.5,
            "Image-wrap sheet width must be 2×trim + spine + 2×wrap")
        XCTAssertEqual(layout.sheetSize.height, expectedH, accuracy: 0.5,
            "Image-wrap sheet height must be trim + 2×wrap")
    }

    /// For a dust-jacket: sheetWidth = 2 × trimWidth + spineWidth + 2 × flapWidth (3.5")
    /// Height = trimHeight + 2 × bleed (0.125")
    func testDustJacketSheetSize() {
        let trimW: Double = 8.0
        let trimH: Double = 10.0
        let spine: Double = 0.55
        let flap:  Double = CoverCaliperConstants.dustJacketFlapWidth  // 3.5"
        let bleed: Double = CoverCaliperConstants.dustJacketBleed      // 0.125"

        let layout = CoverGeometry.buildLayout(
            trimWidthInches:  trimW,
            trimHeightInches: trimH,
            spineWidthInches: spine,
            coverType: .hardcoverDustJacket
        )

        let expectedW = CGFloat((2 * trimW + spine + 2 * flap) * 72.0)
        let expectedH = CGFloat((trimH + 2 * bleed) * 72.0)

        XCTAssertEqual(layout.sheetSize.width,  expectedW, accuracy: 0.5,
            "Dust-jacket sheet width must be 2×trim + spine + 2×flap")
        XCTAssertEqual(layout.sheetSize.height, expectedH, accuracy: 0.5,
            "Dust-jacket sheet height must be trim + 2×bleed")
    }

    // MARK: - 3. Panel rects tile the trim region without overlap

    /// The three trim panels (back, spine, front) must be contiguous and exactly
    /// span the TrimBox region (leftOuter … rightOuter).
    func testPanelRectsTileTheTrimRegion() {
        let layout = CoverGeometry.buildLayout(
            trimWidthInches:  7.0,
            trimHeightInches: 7.0,
            spineWidthInches: 0.4,
            coverType: .softcover
        )

        // Back panel ends where spine begins.
        XCTAssertEqual(layout.backPanelRect.maxX, layout.spinePanelRect.minX, accuracy: 0.01,
            "Back panel right edge must touch spine left edge")

        // Spine ends where front panel begins.
        XCTAssertEqual(layout.spinePanelRect.maxX, layout.frontPanelRect.minX, accuracy: 0.01,
            "Spine right edge must touch front panel left edge")

        // Back panel starts at leftOuter.
        XCTAssertEqual(layout.backPanelRect.minX, layout.leftOuterWidth, accuracy: 0.01,
            "Back panel must start at leftOuterWidth")

        // Front panel ends at sheetWidth - rightOuter.
        let expectedFrontMaxX = layout.sheetSize.width - layout.rightOuterWidth
        XCTAssertEqual(layout.frontPanelRect.maxX, expectedFrontMaxX, accuracy: 0.01,
            "Front panel must end at sheetWidth - rightOuterWidth")

        // All panels share the same top, height, and bottom.
        XCTAssertEqual(layout.backPanelRect.minY,  layout.spinePanelRect.minY,  accuracy: 0.01)
        XCTAssertEqual(layout.backPanelRect.minY,  layout.frontPanelRect.minY,  accuracy: 0.01)
        XCTAssertEqual(layout.backPanelRect.height, layout.spinePanelRect.height, accuracy: 0.01)
        XCTAssertEqual(layout.backPanelRect.height, layout.frontPanelRect.height, accuracy: 0.01)
    }

    /// Panel widths must match the declared trimWidth (converted to points).
    func testPanelWidths() {
        let trimW: Double = 8.0
        let spine: Double = 0.45
        let layout = CoverGeometry.buildLayout(
            trimWidthInches:  trimW,
            trimHeightInches: 10.0,
            spineWidthInches: spine,
            coverType: .softcover
        )

        let expectedPanelW = CGFloat(trimW * 72.0)
        let expectedSpineW = CGFloat(spine * 72.0)

        XCTAssertEqual(layout.backPanelRect.width,  expectedPanelW, accuracy: 0.5)
        XCTAssertEqual(layout.frontPanelRect.width, expectedPanelW, accuracy: 0.5)
        XCTAssertEqual(layout.spinePanelRect.width, expectedSpineW, accuracy: 0.5)
    }

    // MARK: - 4. Fold positions are correct

    func testFoldPositions_softcover() {
        let trimW: Double = 8.0
        let spine: Double = 0.5
        let bleed: Double = CoverCaliperConstants.softcoverBleed

        let layout = CoverGeometry.buildLayout(
            trimWidthInches:  trimW,
            trimHeightInches: 10.0,
            spineWidthInches: spine,
            coverType: .softcover
        )

        let bleedPts  = CGFloat(bleed  * 72.0)
        let trimWPts  = CGFloat(trimW  * 72.0)
        let spinePts  = CGFloat(spine  * 72.0)

        XCTAssertEqual(layout.leftPanelFoldX,    bleedPts,                         accuracy: 0.5)
        XCTAssertEqual(layout.backSpineFoldX,    bleedPts + trimWPts,               accuracy: 0.5)
        XCTAssertEqual(layout.frontSpineFoldX,   bleedPts + trimWPts + spinePts,    accuracy: 0.5)
        XCTAssertEqual(layout.rightPanelFoldX,   bleedPts + 2 * trimWPts + spinePts, accuracy: 0.5)
    }

    // MARK: - 5. Dust-jacket flap rects are present / absent as expected

    func testDustJacket_hasFlapRects() {
        let layout = CoverGeometry.buildLayout(
            trimWidthInches:  8.0,
            trimHeightInches: 10.0,
            spineWidthInches: 0.5,
            coverType: .hardcoverDustJacket
        )
        XCTAssertNotNil(layout.leftFlapRect,  "Dust jacket must have a left flap rect")
        XCTAssertNotNil(layout.rightFlapRect, "Dust jacket must have a right flap rect")

        // Flap widths must equal the dust-jacket flap constant (in points).
        let expectedFlapW = CGFloat(CoverCaliperConstants.dustJacketFlapWidth * 72.0)
        XCTAssertEqual(layout.leftFlapRect!.width,  expectedFlapW, accuracy: 0.5)
        XCTAssertEqual(layout.rightFlapRect!.width, expectedFlapW, accuracy: 0.5)
    }

    func testSoftcover_noFlapRects() {
        let layout = CoverGeometry.buildLayout(
            trimWidthInches:  8.0,
            trimHeightInches: 10.0,
            spineWidthInches: 0.5,
            coverType: .softcover
        )
        XCTAssertNil(layout.leftFlapRect,  "Softcover must not have a left flap rect")
        XCTAssertNil(layout.rightFlapRect, "Softcover must not have a right flap rect")
    }

    func testImageWrap_noFlapRects() {
        let layout = CoverGeometry.buildLayout(
            trimWidthInches:  8.0,
            trimHeightInches: 10.0,
            spineWidthInches: 0.5,
            coverType: .hardcoverImageWrap
        )
        XCTAssertNil(layout.leftFlapRect)
        XCTAssertNil(layout.rightFlapRect)
    }

    // MARK: - 6. TrimBox in PDF bottom-left coords

    /// The TrimBoxRectForPDF must be offset from the sheet bottom and centered
    /// horizontally (excluding outer edges).
    func testTrimBoxRectForPDF_softcover() {
        let trimW: Double = 8.0
        let trimH: Double = 10.0
        let spine: Double = 0.5
        let bleed: Double = CoverCaliperConstants.softcoverBleed

        let layout = CoverGeometry.buildLayout(
            trimWidthInches:  trimW,
            trimHeightInches: trimH,
            spineWidthInches: spine,
            coverType: .softcover
        )

        let bleedPts  = CGFloat(bleed * 72.0)
        let trimWPts  = CGFloat(trimW * 72.0)
        let trimHPts  = CGFloat(trimH * 72.0)
        let spinePts  = CGFloat(spine * 72.0)

        let tb = layout.trimBoxRectForPDF

        // x = leftOuterWidth = bleedPts
        XCTAssertEqual(tb.minX, bleedPts, accuracy: 0.5)

        // width = 2×trimW + spine (in points)
        XCTAssertEqual(tb.width, 2 * trimWPts + spinePts, accuracy: 0.5)

        // height = trimHeight (in points)
        XCTAssertEqual(tb.height, trimHPts, accuracy: 0.5)

        // y (bottom-left) = bleedPts (bleed is same on bottom)
        XCTAssertEqual(tb.minY, bleedPts, accuracy: 0.5)
    }

    // MARK: - 7. interiorPageCount helper

    func testInteriorPageCount_countsNonCoverSpreads() {
        let project = makeProject(interiorSpreadCount: 15)
        XCTAssertEqual(CoverGeometry.interiorPageCount(project: project), 30,
            "15 interior spreads × 2 pages each = 30 interior pages")
    }

    func testInteriorPageCount_coverOnlyProject() {
        // A project with only a cover spread has zero interior pages.
        let spec = BookSpec()
        let project = BookProject(
            title: "Cover Only",
            spec: spec,
            spreads: [Spread.makeCover()],
            assets: [],
            schemaVersion: 1
        )
        XCTAssertEqual(CoverGeometry.interiorPageCount(project: project), 0)
    }

    // MARK: - 8. Cover-export smoke test

    /// Builds a minimal project with a cover spread, calls `exportCover`, reopens
    /// the output with `PDFDocument`, and verifies: pageCount == 1 and MediaBox
    /// width ≈ the expected cover-sheet width.
    func testExportCover_producesReadableSinglePagePDF() throws {
        let project = makeProject(
            coverType: .softcover,
            paperType: .standard,
            interiorSpreadCount: 10
        )

        // Wrap in a SmartFotoDocument.
        var doc = SmartFotoDocument()
        doc.project = project

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoverSmokeTest_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        try PDFExporter.exportCover(document: doc, to: tmpURL)

        // Verify the file exists and is non-empty.
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpURL.path),
            "Cover PDF must exist at \(tmpURL.path)")

        let attrs = try FileManager.default.attributesOfItem(atPath: tmpURL.path)
        let fileSize = attrs[.size] as? Int ?? 0
        XCTAssertGreaterThan(fileSize, 0, "Cover PDF must be non-empty")

        // Verify page count == 1.
        guard let pdfDoc = PDFDocument(url: tmpURL) else {
            XCTFail("Could not open cover PDF with PDFDocument")
            return
        }
        XCTAssertEqual(pdfDoc.pageCount, 1, "Cover PDF must have exactly 1 page")

        // Verify MediaBox width ≈ the expected cover-sheet width.
        guard let page = pdfDoc.page(at: 0) else {
            XCTFail("Could not get page 0 from cover PDF")
            return
        }
        let mediaBox = page.bounds(for: .mediaBox)
        let layout   = CoverGeometry.layout(for: project)
        XCTAssertEqual(mediaBox.width,  layout.sheetSize.width,  accuracy: 2.0,
            "Cover PDF MediaBox width must match the computed cover-sheet width")
        XCTAssertEqual(mediaBox.height, layout.sheetSize.height, accuracy: 2.0,
            "Cover PDF MediaBox height must match the computed cover-sheet height")
    }

    /// Exporting a cover when there is no cover spread must throw `.noCoverSpread`.
    func testExportCover_noCoverSpread_throws() {
        let spec = BookSpec()
        var doc = SmartFotoDocument()
        doc.project = BookProject(
            title: "No Cover",
            spec: spec,
            spreads: (0 ..< 10).map { _ in Spread.makeBlank() },
            assets: [],
            schemaVersion: 1
        )

        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("CoverNoSpread_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        XCTAssertThrowsError(try PDFExporter.exportCover(document: doc, to: tmpURL)) { error in
            XCTAssertTrue(error is PDFExportError,
                "Should throw PDFExportError, got \(type(of: error))")
            if let e = error as? PDFExportError {
                XCTAssertEqual(e, .noCoverSpread)
            }
        }
    }
}

// MARK: - CoverPreflightTests

final class CoverPreflightTests: XCTestCase {

    private func makeProject(withCover: Bool = true, frontEmpty: Bool = true, backEmpty: Bool = true) -> BookProject {
        var spreads: [Spread] = []

        if withCover {
            var cover = Spread.makeCover()
            if !frontEmpty {
                // Place a dummy text on the front page.
                cover.rightPage.texts = [TextElement(string: "Front Cover Title")]
            }
            if !backEmpty {
                cover.leftPage.texts = [TextElement(string: "Back Cover Text")]
            }
            spreads.append(cover)
        }

        // 10 interior spreads to satisfy minPages.
        spreads += (0 ..< 10).map { _ in Spread.makeBlank() }

        return BookProject(
            title: "Test",
            spec: BookSpec(),
            spreads: spreads,
            assets: [],
            schemaVersion: 1
        )
    }

    func testNoCoverSpread_producesWarning() {
        let project = makeProject(withCover: false)
        let interior = project.spreads.filter { !$0.isCover }
        let issues = ExportPreflight.checkCoverSpread(
            project: project,
            interiorSpreads: interior
        )
        XCTAssertTrue(issues.contains { $0.message.contains("No cover spread") },
            "Should warn when no cover spread exists")
    }

    func testEmptyFrontCover_producesWarning() {
        let project = makeProject(withCover: true, frontEmpty: true, backEmpty: false)
        let interior = project.spreads.filter { !$0.isCover }
        let issues = ExportPreflight.checkCoverSpread(
            project: project,
            interiorSpreads: interior
        )
        XCTAssertTrue(issues.contains { $0.message.lowercased().contains("front cover") },
            "Should warn about empty front cover page")
    }

    func testEmptyBackCover_producesWarning() {
        let project = makeProject(withCover: true, frontEmpty: false, backEmpty: true)
        let interior = project.spreads.filter { !$0.isCover }
        let issues = ExportPreflight.checkCoverSpread(
            project: project,
            interiorSpreads: interior
        )
        XCTAssertTrue(issues.contains { $0.message.lowercased().contains("back cover") },
            "Should warn about empty back cover page")
    }

    func testPopulatedCoverPages_noEmptyWarning() {
        let project = makeProject(withCover: true, frontEmpty: false, backEmpty: false)
        let interior = project.spreads.filter { !$0.isCover }
        let issues = ExportPreflight.checkCoverSpread(
            project: project,
            interiorSpreads: interior
        )
        let emptyWarnings = issues.filter {
            $0.message.lowercased().contains("front cover") ||
            $0.message.lowercased().contains("back cover")
        }
        XCTAssertTrue(emptyWarnings.isEmpty,
            "No empty-page warnings expected when both cover pages have content")
    }

    func testSpineWidthNotice_alwaysPresent() {
        // The spine-width notice is always emitted (it's informational).
        let project = makeProject(withCover: true, frontEmpty: false, backEmpty: false)
        let interior = project.spreads.filter { !$0.isCover }
        let issues = ExportPreflight.checkCoverSpread(
            project: project,
            interiorSpreads: interior
        )
        XCTAssertTrue(issues.contains { $0.message.contains("spine width") },
            "Should always emit a spine-width notice")
    }

    func testIsPageEmpty_emptyPage() {
        let page = Page.makeBlank()
        XCTAssertTrue(ExportPreflight.isPageEmpty(page),
            "A fresh blank page with no assets and no text should be considered empty")
    }

    func testIsPageEmpty_withText() {
        var page = Page.makeBlank()
        page.texts = [TextElement(string: "Hello")]
        XCTAssertFalse(ExportPreflight.isPageEmpty(page),
            "A page with text should not be empty")
    }

    func testIsPageEmpty_withPhoto() {
        var page = Page.makeBlank()
        let assetID = UUID()
        page.frames = [PhotoFrame(slotIndex: 0, assetID: assetID)]
        XCTAssertFalse(ExportPreflight.isPageEmpty(page),
            "A page with a placed photo should not be empty")
    }
}
