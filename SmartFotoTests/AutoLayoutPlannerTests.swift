import XCTest
@testable import SmartFoto

final class AutoLayoutPlannerTests: XCTestCase {

    func testPackEvenlyDistributesPages() {
        let pages = AutoLayoutPlanner.packPages(photoCount: 7, maxPerPage: 4)
        XCTAssertEqual(pages, [4, 3])
    }

    func testPackSinglePageWhenUnderMax() {
        XCTAssertEqual(AutoLayoutPlanner.packPages(photoCount: 3, maxPerPage: 4), [3])
    }

    func testPackThreePagesBalanced() {
        XCTAssertEqual(AutoLayoutPlanner.packPages(photoCount: 10, maxPerPage: 4), [4, 3, 3])
    }

    func testPackZeroPhotosIsEmpty() {
        XCTAssertEqual(AutoLayoutPlanner.packPages(photoCount: 0, maxPerPage: 4), [])
    }

    func testMakePageUsesCountMatchedTemplateAndAssignsBestToSlotZero() {
        let lo = ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.2)
        let hi = ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.9)
        let mid = ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.5)

        let page = AutoLayoutPlanner.makePage(from: [lo, hi, mid])

        XCTAssertEqual(page.templateID, LayoutTemplate.template(forPhotoCount: 3).id)
        XCTAssertEqual(page.frames.count, 3)
        XCTAssertEqual(page.photoCount, 3)
        let slot0 = page.frames.first { $0.slotIndex == 0 }
        XCTAssertEqual(slot0?.assetID, hi.assetID)
    }

    func testMakePageEmptyForNoPhotos() {
        let page = AutoLayoutPlanner.makePage(from: [])
        XCTAssertEqual(page.photoCount, 0)
    }
}
