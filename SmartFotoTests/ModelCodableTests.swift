import XCTest
@testable import SmartFoto

final class ModelCodableTests: XCTestCase {

    // MARK: - 1. BookProject Codable round-trip

    func testBookProjectCodableRoundTrip() throws {
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .hardcoverImageWrap,
            paperType: .premiumLustre
        )
        let original = BookProject.new(spec: spec)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(original)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(BookProject.self, from: data)

        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.title, original.title)
        XCTAssertEqual(decoded.spec.blurbSizeID, original.spec.blurbSizeID)
        XCTAssertEqual(decoded.spec.coverType, original.spec.coverType)
        XCTAssertEqual(decoded.spec.paperType, original.spec.paperType)
        XCTAssertEqual(decoded.spreads.count, original.spreads.count)
        XCTAssertEqual(decoded.schemaVersion, 1)
    }

    func testBookProjectHasCorrectMinSpreads() {
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .standard
        )
        let project = BookProject.new(spec: spec)
        let interiorSpreads = project.spreads.filter { !$0.isCover }
        let interiorPages = interiorSpreads.count * 2
        XCTAssertGreaterThanOrEqual(interiorPages, BookSpec.minPages,
                                    "New book must have at least \(BookSpec.minPages) interior pages")
        XCTAssertTrue(interiorPages.isMultiple(of: 2), "Interior page count must be even")
    }

    func testBookProjectHasCoverSpread() {
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .standard
        )
        let project = BookProject.new(spec: spec)
        XCTAssertTrue(project.spreads.first?.isCover == true, "First spread must be cover")
    }

    // MARK: - 2. BookSpec page count validation

    func testPageCountValidEvenMinimum() {
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .standard
        )
        XCTAssertTrue(spec.isValidPageCount(20), "20 pages should be valid")
        XCTAssertTrue(spec.isValidPageCount(22), "22 pages should be valid")
        XCTAssertTrue(spec.isValidPageCount(440), "440 pages should be valid for standard paper")
    }

    func testPageCountInvalidBelowMin() {
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .standard
        )
        XCTAssertFalse(spec.isValidPageCount(18), "18 pages should be invalid (below min 20)")
        XCTAssertFalse(spec.isValidPageCount(0),  "0 pages should be invalid")
    }

    func testPageCountInvalidOdd() {
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .standard
        )
        XCTAssertFalse(spec.isValidPageCount(21), "21 pages should be invalid (odd)")
        XCTAssertFalse(spec.isValidPageCount(23), "23 pages should be invalid (odd)")
    }

    func testPageCountInvalidAboveMax() {
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .premiumLustre
        )
        // Premium Lustre max is 240 for standard-portrait-8x10
        XCTAssertFalse(spec.isValidPageCount(242), "242 pages should be invalid (exceeds premiumLustre max of 240)")
        XCTAssertTrue(spec.isValidPageCount(240),  "240 pages should be valid for premiumLustre")
    }

    func testPageCountViolationMessages() {
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .standard
        )
        XCTAssertNil(spec.pageCountViolation(for: 20),  "20 pages should have no violation")
        XCTAssertNotNil(spec.pageCountViolation(for: 18),  "18 pages should have a violation")
        XCTAssertNotNil(spec.pageCountViolation(for: 21),  "21 pages should have a violation")
        XCTAssertNotNil(spec.pageCountViolation(for: 442), "442 pages should have a violation")
    }

    // MARK: - 3. LayoutTemplate built-in library

    func testBuiltInTemplateFrameRectsNormalized() {
        for template in LayoutTemplate.builtIn {
            for rect in template.frameRects {
                XCTAssertGreaterThanOrEqual(rect.x, 0.0, "\(template.id): rect.x must be >= 0")
                XCTAssertGreaterThanOrEqual(rect.y, 0.0, "\(template.id): rect.y must be >= 0")
                XCTAssertLessThanOrEqual(rect.x + rect.width,  1.0 + 1e-9,
                                          "\(template.id): rect right edge must be <= 1")
                XCTAssertLessThanOrEqual(rect.y + rect.height, 1.0 + 1e-9,
                                          "\(template.id): rect bottom edge must be <= 1")
                XCTAssertGreaterThan(rect.width,  0.0, "\(template.id): rect.width must be > 0")
                XCTAssertGreaterThan(rect.height, 0.0, "\(template.id): rect.height must be > 0")
            }
        }
    }

    func testBuiltInCoversAllPhotoCounts() {
        // The library should be rich (grids, strips, hero, mosaics) and provide at
        // least one layout for every photo count 1…16 so auto-arrange/cycling work.
        XCTAssertGreaterThanOrEqual(LayoutTemplate.builtIn.count, 30)
        for count in 1...16 {
            XCTAssertTrue(
                LayoutTemplate.builtIn.contains { $0.slotCount == count },
                "Expected at least one template with \(count) slots"
            )
        }
    }

    func testLayoutTemplateLookup() {
        let fullBleed = LayoutTemplate.template(for: LayoutTemplate.fullBleedID)
        XCTAssertNotNil(fullBleed, "Full-bleed template must exist")
        XCTAssertEqual(fullBleed?.frameRects.count, 1)
    }

    func testLayoutTemplateCodableRoundTrip() throws {
        let template = LayoutTemplate.builtIn[0]
        let data = try JSONEncoder().encode(template)
        let decoded = try JSONDecoder().decode(LayoutTemplate.self, from: data)
        XCTAssertEqual(decoded.id, template.id)
        XCTAssertEqual(decoded.frameRects.count, template.frameRects.count)
    }

    // MARK: - 4. BlurbCatalog

    func testBlurbCatalogLoads() {
        let sizes = BlurbCatalog.shared.sizes
        XCTAssertFalse(sizes.isEmpty, "BlurbCatalog must load at least one size")
    }

    func testBlurbCatalogLookupByID() throws {
        let size = try XCTUnwrap(BlurbCatalog.shared.size(for: "standard-portrait-8x10"),
                                 "standard-portrait-8x10 must be present in the catalog")
        XCTAssertEqual(size.trimWidthInches,  8.0,  accuracy: 0.001)
        XCTAssertEqual(size.trimHeightInches, 10.0, accuracy: 0.001)
    }

    func testBlurbCatalogUnknownIDReturnsNil() {
        XCTAssertNil(BlurbCatalog.shared.size(for: "nonexistent-id"))
    }

    func testAllSizesHaveValidBleedAndMargin() {
        for size in BlurbCatalog.shared.sizes {
            XCTAssertGreaterThan(size.bleedInches, 0,
                                  "\(size.id): bleed must be > 0")
            XCTAssertGreaterThan(size.safeMarginInches, 0,
                                  "\(size.id): safe margin must be > 0")
            XCTAssertFalse(size.supportedCoverTypes.isEmpty,
                           "\(size.id): must support at least one cover type")
            XCTAssertFalse(size.supportedPaperTypes.isEmpty,
                           "\(size.id): must support at least one paper type")
        }
    }

    // MARK: - 5. BackgroundFill Codable round-trip

    func testBackgroundFillCodableNone() throws {
        let fill = BackgroundFill.none
        let data = try JSONEncoder().encode(fill)
        let decoded = try JSONDecoder().decode(BackgroundFill.self, from: data)
        XCTAssertEqual(decoded, fill)
    }

    func testBackgroundFillCodableColor() throws {
        let fill = BackgroundFill.color(hex: "#FF5500")
        let data = try JSONEncoder().encode(fill)
        let decoded = try JSONDecoder().decode(BackgroundFill.self, from: data)
        XCTAssertEqual(decoded, fill)
    }

    func testBackgroundFillWhiteConvenience() throws {
        let data    = try JSONEncoder().encode(BackgroundFill.white)
        let decoded = try JSONDecoder().decode(BackgroundFill.self, from: data)
        XCTAssertEqual(decoded, .color(hex: "#FFFFFF"))
    }

    // MARK: - 6. Asset placedDPI calculation

    func testAssetPlacedDPI() {
        let asset = Asset(
            id: UUID(),
            originalFileName: "test.jpg",
            relativePath: "test.jpg",
            thumbnailRelativePath: "test_thumb.jpg",
            pixelWidth: 3000,
            pixelHeight: 2000,
            captureDate: nil
        )
        // 3000px wide placed in 10-inch-wide frame = 300 DPI
        let dpi = asset.placedDPI(frameWidthInches: 10.0, frameHeightInches: 6.67)
        XCTAssertNotNil(dpi)
        XCTAssertEqual(dpi!, 300.0, accuracy: 1.0)
    }

    func testAssetPlacedDPIZeroFrameReturnsNil() {
        let asset = Asset(
            id: UUID(),
            originalFileName: "test.jpg",
            relativePath: "test.jpg",
            thumbnailRelativePath: "test_thumb.jpg",
            pixelWidth: 3000,
            pixelHeight: 2000,
            captureDate: nil
        )
        XCTAssertNil(asset.placedDPI(frameWidthInches: 0, frameHeightInches: 6))
        XCTAssertNil(asset.placedDPI(frameWidthInches: 10, frameHeightInches: 0))
    }
}
