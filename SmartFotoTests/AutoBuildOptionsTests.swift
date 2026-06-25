import XCTest
@testable import SmartFoto

final class AutoBuildOptionsTests: XCTestCase {
    func testDefaults() {
        let o = AutoLayoutOptions.default
        XCTAssertEqual(o.allowedPageSizes, [1, 2, 3, 4])
        XCTAssertNil(o.targetPageCount)
        XCTAssertEqual(o.sortOrder, .date)
    }

    func testMaxPhotosPerPageIsMaxOfAllowed() {
        var o = AutoLayoutOptions.default
        o.allowedPageSizes = [1, 4, 9, 16]
        XCTAssertEqual(o.maxPhotosPerPage, 16)
        o.allowedPageSizes = []
        XCTAssertEqual(o.maxPhotosPerPage, 1) // never zero
    }

    func testSortOrderCases() {
        XCTAssertEqual(BookSortOrder.allCases.count, 3)
    }

    func testScoredAssetNameDefaultsEmpty() {
        let s = ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.5)
        XCTAssertEqual(s.name, "")
    }
}
