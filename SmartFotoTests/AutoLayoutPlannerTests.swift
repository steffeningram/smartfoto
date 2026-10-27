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

    private func scoredP(_ score: Double, aspect: Double, focal: CGPoint? = nil) -> ScoredAsset {
        ScoredAsset(assetID: UUID(), captureDate: nil, score: score, imageAspect: aspect, focalPoint: focal)
    }

    func testMakePagePlacesBestPhotoInLargestSlot() {
        let photos = [scoredP(0.9, aspect: 1.0), scoredP(0.2, aspect: 1.0), scoredP(0.3, aspect: 1.0)]
        let page = AutoLayoutPlanner.makePage(from: photos, pageAspect: 1.18)
        let tmpl = LayoutTemplate.template(for: page.templateID)
        XCTAssertNotNil(tmpl)
        let areas = tmpl!.frameRects.map { $0.cgRect.width * $0.cgRect.height }
        let bestFrame = page.frames.first { $0.assetID == photos[0].assetID }!
        let bestRect = tmpl!.frameRects[bestFrame.slotIndex].cgRect
        XCTAssertEqual(bestRect.width * bestRect.height, areas.max()!, accuracy: 1e-9)
    }

    func testMakePageEmptyForNoPhotos() {
        let page = AutoLayoutPlanner.makePage(from: [], pageAspect: 1.18)
        XCTAssertEqual(page.photoCount, 0)
    }

    func testMakePageAppliesSmartCropForFocalPoint() {
        let photos = [scoredP(0.9, aspect: 0.66, focal: CGPoint(x: 0.5, y: 0.1))]
        let page = AutoLayoutPlanner.makePage(from: photos, pageAspect: 1.6)
        XCTAssertNotEqual(page.frames.first!.transform, .identity)
    }

    func testMakePageProceduralPlacesAllForLargeCount() {
        let photos = (0..<7).map { _ in scoredP(0.5, aspect: Double.random(in: 0.6...1.6)) }
        let page = AutoLayoutPlanner.makePage(from: photos, pageAspect: 1.18)
        XCTAssertEqual(page.frames.count, 7)
        XCTAssertEqual(page.frames.compactMap { $0.assetID }.count, 7)
    }

    private func scene(_ n: Int) -> [ScoredAsset] {
        (0..<n).map { ScoredAsset(assetID: UUID(), captureDate: nil, score: Double($0) / 10.0) }
    }

    func testPlanPreservesCoverAtIndexZero() {
        let cover = Spread.makeCover()
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(2)], coverSpread: cover, options: .default, pageAspect: 1.18
        )
        XCTAssertEqual(spreads.first?.id, cover.id)
        XCTAssertTrue(spreads.first?.isCover ?? false)
    }

    func testPlanPadsToMinimumInteriorSpreads() {
        var opts = AutoLayoutOptions.default
        opts.minInteriorSpreads = 10
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(2)], coverSpread: .makeCover(), options: opts, pageAspect: 1.18
        )
        XCTAssertGreaterThanOrEqual(spreads.count, 11)
    }

    func testPlanStartsEachSceneOnANewPageWithoutBlankPages() {
        // Scenes never share a page, but a scene ending on a left page no
        // longer leaves the facing page blank mid-book.
        var opts = AutoLayoutOptions.default
        opts.allowedPageSizes = [1, 2, 3, 4]
        opts.minInteriorSpreads = 0
        let first = scene(2), second = scene(2)
        let spreads = AutoLayoutPlanner.plan(
            scenes: [first, second], coverSpread: .makeCover(), options: opts, pageAspect: 1.18
        )
        let interior = spreads.filter { !$0.isCover }
        XCTAssertEqual(interior.count, 1)
        XCTAssertEqual(Set(interior[0].leftPage.frames.compactMap(\.assetID)), Set(first.map(\.assetID)))
        XCTAssertEqual(Set(interior[0].rightPage.frames.compactMap(\.assetID)), Set(second.map(\.assetID)))
    }

    func testPlanSplitsLargeSceneAcrossSpreads() {
        var opts = AutoLayoutOptions.default
        opts.allowedPageSizes = [1, 2, 3, 4]
        opts.minInteriorSpreads = 0
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(12)], coverSpread: .makeCover(), options: opts, pageAspect: 1.18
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

    func testPlanThreadsPageAspectAndPlacesAll() {
        let scenes = [[scoredP(0.5, aspect: 1.0), scoredP(0.4, aspect: 1.0), scoredP(0.3, aspect: 1.0)]]
        var opts = AutoLayoutOptions.default; opts.minInteriorSpreads = 0
        let spreads = AutoLayoutPlanner.plan(scenes: scenes, coverSpread: .makeCover(),
                                             options: opts, pageAspect: 1.18)
        let placed = spreads.filter { !$0.isCover }
            .reduce(0) { $0 + $1.leftPage.frames.compactMap { $0.assetID }.count
                            + $1.rightPage.frames.compactMap { $0.assetID }.count }
        XCTAssertEqual(placed, 3)
    }

    // MARK: - distribute

    func testDistributeSumsToPhotoCount() {
        for n in 1...40 {
            let sizes = AutoLayoutPlanner.distribute(photoCount: n, pageCount: 5, allowedSizes: [1, 2, 3, 4])
            XCTAssertEqual(sizes.reduce(0, +), n, "sizes must sum to \(n)")
            XCTAssertTrue(sizes.allSatisfy { $0 >= 1 }, "no empty pages")
        }
    }

    func testDistributeUsesOnlyAllowedSizesWhenOneIsAllowed() {
        let sizes = AutoLayoutPlanner.distribute(photoCount: 17, pageCount: 4, allowedSizes: [1, 4, 9, 16])
        XCTAssertEqual(sizes.reduce(0, +), 17)
        XCTAssertTrue(sizes.allSatisfy { [1, 4, 9, 16].contains($0) }, "got \(sizes)")
    }

    func testDistributeApproachesTargetPageCount() {
        // 24 photos, target 6 pages, sizes 1–4 → 6 pages of 4.
        let sizes = AutoLayoutPlanner.distribute(photoCount: 24, pageCount: 6, allowedSizes: [1, 2, 3, 4])
        XCTAssertEqual(sizes.count, 6)
        XCTAssertEqual(sizes.reduce(0, +), 24)
    }

    func testDistributePageCountIsGoalNotDropping() {
        // Many photos but only size 1 allowed → can't honor a tiny target without
        // dropping; page count must grow to keep every photo (page count is goal,
        // but no-drop is the hard invariant).
        let sizes = AutoLayoutPlanner.distribute(photoCount: 30, pageCount: 5, allowedSizes: [1])
        XCTAssertEqual(sizes, Array(repeating: 1, count: 30))
    }

    func testDistributeRemainderFallbackWhenOneNotAllowed() {
        // Only 4-up allowed, 10 photos → [4,4,2]; the trailing 2 keeps all photos.
        let sizes = AutoLayoutPlanner.distribute(photoCount: 10, pageCount: 3, allowedSizes: [4])
        XCTAssertEqual(sizes.reduce(0, +), 10)
        XCTAssertEqual(sizes.filter { $0 == 4 }.count, 2)
    }

    func testSuggestedPageCountReasonable() {
        let p = AutoLayoutPlanner.suggestedPageCount(photoCount: 40, allowedSizes: [1, 2, 3, 4])
        XCTAssertGreaterThanOrEqual(p, 10)   // ≥ Blurb floor area
        XCTAssertLessThanOrEqual(p, 40)
    }

    func testPlanHonorsTargetPageCountAcrossScenes() {
        func scene(_ n: Int, day: Int) -> [ScoredAsset] {
            (0..<n).map { i in
                ScoredAsset(assetID: UUID(),
                            captureDate: Date(timeIntervalSince1970: TimeInterval(day * 86_400 + i)),
                            score: 0.8)
            }
        }
        var opts = AutoLayoutOptions.default
        opts.allowedPageSizes = [1, 2, 3, 4]
        // 40 photos at avg 2.5/page → 16 pages is exactly feasible (each scene of
        // 20 → 8 pages). Target must be reachable without dropping photos, since
        // no-drop dominates the page-count goal (40 photos / max size 4 needs ≥10
        // pages, so a target below 10 could never be honored).
        opts.targetPageCount = 16
        opts.minInteriorSpreads = 1
        let scenes = [scene(20, day: 0), scene(20, day: 1)] // 40 photos
        let spreads = AutoLayoutPlanner.plan(scenes: scenes, coverSpread: .makeCover(),
                                             options: opts, pageAspect: 0.8)
        // Count interior pages that actually hold photos.
        let photoPages = spreads.filter { !$0.isCover }.flatMap { [$0.leftPage, $0.rightPage] }
            .filter { $0.frames.contains { $0.assetID != nil } }
        XCTAssertEqual(photoPages.count, 16, "feasible target page count should be honored")
        // Every photo placed (no drops).
        let placed = photoPages.flatMap { $0.frames.compactMap { $0.assetID } }.count
        XCTAssertEqual(placed, 40)
    }

    func testPlanKeepsSceneOrderAcrossPages() {
        // One photo per page: the page sequence must follow the scene's order
        // (the chosen book order), not be re-ranked by score.
        let ordered = [0.1, 0.9, 0.3, 0.7].map { ScoredAsset(assetID: UUID(), captureDate: nil, score: $0) }
        var opts = AutoLayoutOptions.default
        opts.allowedPageSizes = [1]
        opts.targetPageCount = 4
        opts.minInteriorSpreads = 0
        let spreads = AutoLayoutPlanner.plan(scenes: [ordered], coverSpread: .makeCover(),
                                             options: opts, pageAspect: 0.8)
        let placedOrder = spreads.filter { !$0.isCover }
            .flatMap { [$0.leftPage, $0.rightPage] }
            .flatMap { $0.frames.compactMap { $0.assetID } }
        XCTAssertEqual(placedOrder, ordered.map(\.assetID))
    }

    func testPlanNilTargetKeepsLegacyVariedBehavior() {
        let scene = (0..<12).map { i in
            ScoredAsset(assetID: UUID(),
                        captureDate: Date(timeIntervalSince1970: TimeInterval(i)), score: 0.7)
        }
        var opts = AutoLayoutOptions.default
        opts.targetPageCount = nil
        opts.minInteriorSpreads = 1
        let spreads = AutoLayoutPlanner.plan(scenes: [scene], coverSpread: .makeCover(),
                                             options: opts, pageAspect: 0.8)
        let placed = spreads.filter { !$0.isCover }
            .flatMap { [$0.leftPage, $0.rightPage] }
            .flatMap { $0.frames.compactMap { $0.assetID } }.count
        XCTAssertEqual(placed, 12)
    }
}
