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

    private func scene(_ n: Int) -> [ScoredAsset] {
        (0..<n).map { ScoredAsset(assetID: UUID(), captureDate: nil, score: Double($0) / 10.0) }
    }

    func testPlanPreservesCoverAtIndexZero() {
        let cover = Spread.makeCover()
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(2)], coverSpread: cover, options: .default
        )
        XCTAssertEqual(spreads.first?.id, cover.id)
        XCTAssertTrue(spreads.first?.isCover ?? false)
    }

    func testPlanPadsToMinimumInteriorSpreads() {
        var opts = AutoLayoutOptions.default
        opts.minInteriorSpreads = 10
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(2)], coverSpread: .makeCover(), options: opts
        )
        XCTAssertGreaterThanOrEqual(spreads.count, 11)
    }

    func testPlanKeepsScenesOnSeparateSpreads() {
        var opts = AutoLayoutOptions.default
        opts.maxPhotosPerPage = 4
        opts.minInteriorSpreads = 0
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(2), scene(2)], coverSpread: .makeCover(), options: opts
        )
        let interior = spreads.filter { !$0.isCover }
        XCTAssertEqual(interior.count, 2)
        XCTAssertEqual(interior[0].leftPage.photoCount, 2)
        XCTAssertEqual(interior[0].rightPage.photoCount, 0)
        XCTAssertEqual(interior[1].leftPage.photoCount, 2)
    }

    func testPlanSplitsLargeSceneAcrossSpreads() {
        var opts = AutoLayoutOptions.default
        opts.maxPhotosPerPage = 4
        opts.minInteriorSpreads = 0
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(12)], coverSpread: .makeCover(), options: opts
        )
        let interior = spreads.filter { !$0.isCover }
        // Varied page sizing spreads a 12-photo scene across multiple spreads;
        // the exact count depends on the layout palette, but every photo must
        // be placed and nothing dropped.
        XCTAssertGreaterThanOrEqual(interior.count, 2)
        let placed = interior.reduce(0) { $0 + $1.leftPage.photoCount + $1.rightPage.photoCount }
        XCTAssertEqual(placed, 12)
    }

    // MARK: - Varied page sizing

    func testPageSizesSumToPhotoCount() {
        for count in 1...40 {
            let sizes = AutoLayoutPlanner.pageSizesForScene(photoCount: count, maxPerPage: 4, seed: count)
            XCTAssertEqual(sizes.reduce(0, +), count, "sizes must place every photo for count \(count)")
            XCTAssertTrue(sizes.allSatisfy { $0 >= 1 && $0 <= 4 }, "each page within 1...maxPerPage for count \(count)")
        }
    }

    func testPageSizesLeadWithHeroForLargeScene() {
        let sizes = AutoLayoutPlanner.pageSizesForScene(photoCount: 12, maxPerPage: 4, seed: 0)
        XCTAssertEqual(sizes.first, 1, "a substantial scene should lead with a single hero page")
    }

    func testPageSizesAreVariedNotAllFour() {
        // The whole point of the fix: a big scene must NOT be all 4-up pages.
        let sizes = AutoLayoutPlanner.pageSizesForScene(photoCount: 24, maxPerPage: 4, seed: 0)
        XCTAssertGreaterThan(Set(sizes).count, 1, "page sizes should vary, not repeat one grid")
    }

    func testPageSizesEmptyForZero() {
        XCTAssertEqual(AutoLayoutPlanner.pageSizesForScene(photoCount: 0, maxPerPage: 4, seed: 3), [])
    }
}
