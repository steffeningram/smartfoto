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

    // MARK: - 2. BookSpec page count validation

    func testPageCountValidation() {
        let spec = BookSpec(
            blurbSizeID: "standard-portrait-8x10",
            coverType: .softcover,
            paperType: .standard
        )

        // Below minimum
        XCTAssertFalse(spec.isValidPageCount(19), "19 pages should be invalid (below min 20)")

        // Exactly at minimum
        XCTAssertTrue(spec.isValidPageCount(20), "20 pages should be valid")

        // Odd – never valid
        XCTAssertFalse(spec.isValidPageCount(21), "21 pages should be invalid (odd)")

        // Even but still large – valid if within paper max
        let maxForStandard = spec.maxPages(for: .standard)
        XCTAssertEqual(maxForStandard, 440)
        XCTAssertTrue(spec.isValidPageCount(440), "440 pages should be valid for standard paper")
        XCTAssertFalse(spec.isValidPageCount(442), "442 pages should be invalid (exceeds max)")
    }

    // MARK: - 3. LayoutTemplate library

    func testLayoutTemplateLibrary() {
        let library = LayoutTemplate.library
        XCTAssertFalse(library.isEmpty, "Template library should not be empty")

        // All frameRects should be in the [0, 1] range
        for template in library {
            for rect in template.frameRects {
                XCTAssertGreaterThanOrEqual(rect.minX, 0, "\(template.id): minX out of range")
                XCTAssertGreaterThanOrEqual(rect.minY, 0, "\(template.id): minY out of range")
                XCTAssertLessThanOrEqual(rect.maxX, 1, "\(template.id): maxX out of range")
                XCTAssertLessThanOrEqual(rect.maxY, 1, "\(template.id): maxY out of range")
            }
        }

        // "full-bleed-1up" must exist
        let fullBleed = LayoutTemplate.template(id: "full-bleed-1up")
        XCTAssertNotNil(fullBleed, "'full-bleed-1up' template must exist")
        XCTAssertEqual(fullBleed?.frameRects.count, 1)
    }

    // MARK: - 4. BlurbCatalog

    func testBlurbCatalogLoadsAndLooksUp() {
        let sizes = BlurbCatalog.shared.sizes
        XCTAssertFalse(sizes.isEmpty, "BlurbCatalog should load at least one size")

        let portrait = BlurbCatalog.shared.size(id: "standard-portrait-8x10")
        XCTAssertNotNil(portrait, "standard-portrait-8x10 must be present in the catalog")
        XCTAssertEqual(portrait?.trimWidthInches, 8.0,
                       accuracy: 0.001, "Trim width should be 8 inches")
        XCTAssertEqual(portrait?.trimHeightInches, 10.0,
                       accuracy: 0.001, "Trim height should be 10 inches")
    }

    // MARK: - 5. Asset DPI calculation

    func testAssetDPICalculation() {
        let asset = Asset(
            originalFileName: "test.jpg",
            relativePath: "test.jpg",
            thumbnailRelativePath: "test_thumb.jpg",
            pixelWidth: 3000,
            pixelHeight: 4000
        )

        // 3000 px wide in a 10-inch-wide frame → 300 DPI
        let dpi = asset.dpi(frameWidthInches: 10.0, frameHeightInches: 13.333)
        XCTAssertEqual(dpi, 300.0, accuracy: 0.01,
                       "3000 px / 10 in should equal 300 DPI")

        // Guard against zero-dimension frames
        XCTAssertEqual(asset.dpi(frameWidthInches: 0, frameHeightInches: 10), 0)
        XCTAssertEqual(asset.dpi(frameWidthInches: 10, frameHeightInches: 0), 0)
    }

    // MARK: - 6. BackgroundFill Codable round-trip

    func testBackgroundFillNoneCodable() throws {
        let original = BackgroundFill.none
        let data     = try JSONEncoder().encode(original)
        let decoded  = try JSONDecoder().decode(BackgroundFill.self, from: data)
        XCTAssertEqual(decoded, .none)
    }

    func testBackgroundFillColorCodable() throws {
        let original = BackgroundFill.color(hex: "#FF5733")
        let data     = try JSONEncoder().encode(original)
        let decoded  = try JSONDecoder().decode(BackgroundFill.self, from: data)
        XCTAssertEqual(decoded, .color(hex: "#FF5733"))
    }

    func testBackgroundFillWhiteConvenience() throws {
        let data    = try JSONEncoder().encode(BackgroundFill.white)
        let decoded = try JSONDecoder().decode(BackgroundFill.self, from: data)
        XCTAssertEqual(decoded, .color(hex: "#FFFFFF"))
    }
}
