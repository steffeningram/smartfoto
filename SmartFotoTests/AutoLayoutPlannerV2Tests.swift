import XCTest
@testable import SmartFoto

/// Target-page planning: exact budgets, varied page sizes, hero pages for
/// standout photos, continuous pagination and template variety.
final class AutoLayoutPlannerV2Tests: XCTestCase {

    private func scene(_ n: Int, score: (Int) -> Double = { _ in 0.6 },
                       aspect: Double = 1.5) -> [ScoredAsset] {
        (0..<n).map { ScoredAsset(assetID: UUID(), captureDate: nil, score: score($0), imageAspect: aspect) }
    }

    private func options(sizes: [Int] = [1, 2, 3, 4], target: Int?) -> AutoLayoutOptions {
        var o = AutoLayoutOptions.default
        o.allowedPageSizes = sizes
        o.targetPageCount = target
        o.minInteriorSpreads = 0
        o.fillCover = false
        return o
    }

    private func interiorPages(_ spreads: [Spread]) -> [Page] {
        spreads.filter { !$0.isCover }.flatMap { [$0.leftPage, $0.rightPage] }
    }

    private func photoPages(_ spreads: [Spread]) -> [Page] {
        interiorPages(spreads).filter { $0.photoCount > 0 }
    }

    // MARK: - Budget

    func testFeasiblePageRange() {
        XCTAssertEqual(AutoLayoutPlanner.feasiblePageRange(photoCount: 40, allowedSizes: [1, 2, 3, 4]), 10...40)
        XCTAssertEqual(AutoLayoutPlanner.feasiblePageRange(photoCount: 40, allowedSizes: [4, 9]), 5...10)
        XCTAssertEqual(AutoLayoutPlanner.feasiblePageRange(photoCount: 3, allowedSizes: [4]), 1...1)
    }

    func testAllocationSumsToTargetAndPrefersEvenScenes() {
        let pages = AutoLayoutPlanner.allocatePages(sceneSizes: [10, 10, 10], target: 12,
                                                    allowedSizes: [1, 2, 3, 4])
        XCTAssertEqual(pages, [4, 4, 4])
        let odd = AutoLayoutPlanner.allocatePages(sceneSizes: [9, 9], target: 10, allowedSizes: [1, 2, 3, 4])
        XCTAssertEqual(odd.reduce(0, +), 10)
        XCTAssertTrue(odd.allSatisfy { $0 % 2 == 0 }, "scenes start on a new spread when possible: \(odd)")
    }

    func testTargetIsHitExactlyAcrossOddSizedScenes() {
        // Today: per-scene rounding + a blank page after every odd scene → 68
        // pages for a 60-page target on a real set.
        let scenes = [scene(7), scene(13), scene(5), scene(21)]
        let spreads = AutoLayoutPlanner.plan(scenes: scenes, coverSpread: .makeCover(),
                                             options: options(target: 24), pageAspect: 0.8)
        XCTAssertEqual(photoPages(spreads).count, 24)
        XCTAssertEqual(interiorPages(spreads).count, 24, "no blank pages")
        XCTAssertEqual(photoPages(spreads).reduce(0) { $0 + $1.photoCount }, 46)
    }

    func testInfeasibleTargetIsClampedToTheMinimum() {
        // 40 photos with at most 4 per page can't fit in 4 pages.
        let spreads = AutoLayoutPlanner.plan(scenes: [scene(40)], coverSpread: .makeCover(),
                                             options: options(target: 4), pageAspect: 0.8)
        XCTAssertEqual(photoPages(spreads).count, 10)
    }

    func testNoBlankPageBeforeTheLastPhotoPage() {
        let spreads = AutoLayoutPlanner.plan(scenes: [scene(3), scene(5), scene(1), scene(6)],
                                             coverSpread: .makeCover(),
                                             options: options(target: 9), pageAspect: 0.8)
        let pages = interiorPages(spreads)
        let lastPhoto = pages.lastIndex { $0.photoCount > 0 }!
        XCTAssertTrue(pages[...lastPhoto].allSatisfy { $0.photoCount > 0 })
    }

    func testUnevenSizeSetsStillHitTheTarget() {
        // With 6 and 9 allowed, 8 photos can't fill one page exactly; the
        // planner used to add pages (86 for an 80-page target on a real set).
        XCTAssertEqual(AutoLayoutPlanner.sequence(photoCount: 8, pageCount: 1, sizes: [6, 9]), [8])
        let scenes = [scene(40), scene(373), scene(180)]
        let spreads = AutoLayoutPlanner.plan(scenes: scenes, coverSpread: .makeCover(),
                                             options: options(sizes: [1, 2, 3, 4, 6, 9], target: 80),
                                             pageAspect: 0.8)
        XCTAssertEqual(photoPages(spreads).count, 80)
        XCTAssertEqual(photoPages(spreads).reduce(0) { $0 + $1.photoCount }, 593)
    }

    // MARK: - Variety

    func testTargetModeMixesPageSizes() {
        // Today `distribute` repeats one size (191 of 202 pages were 3-ups on a
        // real wedding set).
        let spreads = AutoLayoutPlanner.plan(scenes: [scene(60)], coverSpread: .makeCover(),
                                             options: options(target: 24), pageAspect: 0.8)
        let sizes = photoPages(spreads).map(\.photoCount)
        XCTAssertEqual(sizes.reduce(0, +), 60)
        XCTAssertGreaterThanOrEqual(Set(sizes).count, 3, "got \(sizes)")
        let repeats = zip(sizes, sizes.dropFirst()).filter { $0 == $1 }.count
        XCTAssertLessThan(repeats, sizes.count / 3, "sizes should rarely repeat back to back: \(sizes)")
    }

    func testStandoutPhotoGetsAHeroPage() {
        let photos = scene(30, score: { $0 == 17 ? 0.95 : 0.55 })
        let spreads = AutoLayoutPlanner.plan(scenes: [photos], coverSpread: .makeCover(),
                                             options: options(target: 12), pageAspect: 0.8)
        let page = photoPages(spreads).first { $0.frames.contains { $0.assetID == photos[17].assetID } }!
        XCTAssertEqual(page.photoCount, 1)
        XCTAssertEqual(photoPages(spreads).count, 12, "heroes stay within the page budget")
    }

    func testNoHeroPageWhenDisabled() {
        var o = options(target: 12)
        o.heroPages = false
        let photos = scene(30, score: { $0 == 17 ? 0.95 : 0.55 })
        let spreads = AutoLayoutPlanner.plan(scenes: [photos], coverSpread: .makeCover(),
                                             options: o, pageAspect: 0.8)
        let page = photoPages(spreads).first { $0.frames.contains { $0.assetID == photos[17].assetID } }!
        XCTAssertGreaterThan(page.photoCount, 1)
    }

    func testBookOrderIsPreservedWithHeroes() {
        let photos = scene(30, score: { [4, 17, 25].contains($0) ? 0.95 : 0.5 })
        let spreads = AutoLayoutPlanner.plan(scenes: [photos], coverSpread: .makeCover(),
                                             options: options(target: 12), pageAspect: 0.8)
        let placed = photoPages(spreads).map { Set($0.frames.compactMap(\.assetID)) }
        // Pages hold consecutive runs of the scene, in order.
        var cursor = 0
        for ids in placed {
            XCTAssertEqual(ids, Set(photos[cursor..<(cursor + ids.count)].map(\.assetID)))
            cursor += ids.count
        }
        XCTAssertEqual(cursor, 30)
    }

    func testConsecutiveSingles_alternateEquallyGoodTemplates() {
        // Full Bleed and Centered fit a single photo equally well; a run of
        // one-photo pages shouldn't use the same one every time.
        let spreads = AutoLayoutPlanner.plan(scenes: [scene(6)], coverSpread: .makeCover(),
                                             options: options(sizes: [1], target: 6), pageAspect: 0.8)
        let ids = photoPages(spreads).map(\.templateID)
        XCTAssertEqual(ids.count, 6)
        XCTAssertFalse(zip(ids, ids.dropFirst()).contains { $0 == $1 }, "got \(ids)")
    }

    func testTemplateRotationNeverPicksAWorseFit() {
        // Two landscapes on a portrait page: only the stacked layout gives
        // both photos landscape slots, so it is kept on every page.
        let spreads = AutoLayoutPlanner.plan(scenes: [scene(8, aspect: 1.5)], coverSpread: .makeCover(),
                                             options: options(sizes: [2], target: 4), pageAspect: 0.8)
        let ids = Set(photoPages(spreads).map(\.templateID))
        XCTAssertEqual(ids.count, 1, "got \(ids)")
    }

    // MARK: - Cover

    func testEmptyFrontCoverGetsTheBestPhoto() {
        let photos = scene(12, score: { $0 == 7 ? 0.9 : 0.5 }, aspect: 0.75)
        var o = options(target: 6)
        o.fillCover = true
        let cover = Spread.makeCover()
        let spreads = AutoLayoutPlanner.plan(scenes: [photos], coverSpread: cover,
                                             options: o, pageAspect: 0.8)
        let front = spreads[0].rightPage
        XCTAssertEqual(spreads[0].id, cover.id)
        XCTAssertEqual(front.frames.compactMap(\.assetID), [photos[7].assetID])
        XCTAssertEqual(spreads[0].leftPage.photoCount, 0, "the back cover is left alone")
        XCTAssertEqual(photoPages(spreads).reduce(0) { $0 + $1.photoCount }, 12,
                       "the cover photo still appears inside the book")
    }

    func testCoverPrefersAPhotoThatFitsItsShape() {
        // A landscape scoring a little higher loses to a portrait on a
        // portrait cover; a much better landscape still wins.
        let close = [ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.80, imageAspect: 1.5),
                     ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.75, imageAspect: 0.75)]
        XCTAssertEqual(AutoLayoutPlanner.coverPhoto(from: close, pageAspect: 0.8)?.assetID, close[1].assetID)
        let clear = [ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.95, imageAspect: 1.5),
                     ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.60, imageAspect: 0.75)]
        XCTAssertEqual(AutoLayoutPlanner.coverPhoto(from: clear, pageAspect: 0.8)?.assetID, clear[0].assetID)
    }

    func testCoverWithAPhotoOrOptionOffIsUntouched() {
        let photos = scene(6, score: { $0 == 2 ? 0.9 : 0.5 })
        var cover = Spread.makeCover()
        let mine = UUID()
        cover.rightPage.frames[0].assetID = mine
        var o = options(target: 4)
        o.fillCover = true
        let kept = AutoLayoutPlanner.plan(scenes: [photos], coverSpread: cover, options: o, pageAspect: 0.8)
        XCTAssertEqual(kept[0].rightPage.frames.compactMap(\.assetID), [mine])

        o.fillCover = false
        let off = AutoLayoutPlanner.plan(scenes: [photos], coverSpread: .makeCover(), options: o, pageAspect: 0.8)
        XCTAssertEqual(off[0].rightPage.photoCount, 0)
    }
}
