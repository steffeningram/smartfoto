import XCTest
@testable import SmartFoto

final class DuplicateGrouperTests: XCTestCase {

    func testNoDuplicatesKeepsEverything() {
        let scores = [0.5, 0.6, 0.7]
        let result = DuplicateGrouper.dedupe(
            count: 3,
            score: { scores[$0] },
            distance: { _, _ in 1.0 },
            threshold: 0.35
        )
        XCTAssertEqual(result.kept.sorted(), [0, 1, 2])
        XCTAssertTrue(result.dropped.isEmpty)
    }

    func testKeepsBestOfADuplicatePair() {
        let scores = [0.4, 0.9]
        let result = DuplicateGrouper.dedupe(
            count: 2,
            score: { scores[$0] },
            distance: { _, _ in 0.1 },
            threshold: 0.35
        )
        XCTAssertEqual(result.kept, [1])
        XCTAssertEqual(result.dropped.count, 1)
        XCTAssertEqual(result.dropped.first?.index, 0)
        XCTAssertEqual(result.dropped.first?.keptRepresentative, 1)
    }

    func testThreeWayBurstKeepsSingleBest() {
        let scores = [0.3, 0.8, 0.5]
        let result = DuplicateGrouper.dedupe(
            count: 3,
            score: { scores[$0] },
            distance: { _, _ in 0.05 },
            threshold: 0.35
        )
        XCTAssertEqual(result.kept, [1])
        XCTAssertEqual(result.dropped.count, 2)
        XCTAssertTrue(result.dropped.allSatisfy { $0.keptRepresentative == 1 })
    }

    /// Symmetric distance lookup from a list of (i, j, distance) pairs; every
    /// unlisted pair is far apart.
    private func distances(_ pairs: [(Int, Int, Float)]) -> (Int, Int) -> Float {
        { a, b in
            pairs.first { ($0.0 == a && $0.1 == b) || ($0.0 == b && $0.1 == a) }?.2 ?? 1.0
        }
    }

    func testChainOfSimilarShotsDoesNotCollapseIntoOneGroup() {
        // a≈b and b≈c, but a and c are different shots (e.g. a slow pan). A
        // photo may only join a group it is close to EVERY member of.
        let scores = [0.9, 0.5, 0.8]
        let result = DuplicateGrouper.dedupe(
            count: 3,
            score: { scores[$0] },
            distance: distances([(0, 1, 0.2), (1, 2, 0.3), (0, 2, 0.6)]),
            threshold: 0.35
        )
        XCTAssertEqual(result.kept.count, 2, "a and c must both survive")
        XCTAssertTrue(result.kept.contains(0))
        XCTAssertTrue(result.kept.contains(2))
    }

    func testClosestPairsGroupFirst() {
        // b is close to both a (0.30) and c (0.10); a and c are far apart. b
        // belongs with its nearest neighbour c, so a stays on its own.
        let scores = [0.5, 0.4, 0.9]
        let result = DuplicateGrouper.dedupe(
            count: 3,
            score: { scores[$0] },
            distance: distances([(0, 1, 0.30), (1, 2, 0.10), (0, 2, 0.8)]),
            threshold: 0.35
        )
        XCTAssertEqual(result.kept, [0, 2])
        XCTAssertEqual(result.dropped, [DuplicateGrouper.Dropped(index: 1, keptRepresentative: 2)])
    }

    func testTiebreakChoosesRepresentativeWhenScoresEqual() {
        let result = DuplicateGrouper.dedupe(
            count: 2,
            score: { _ in 0.7 },
            tiebreak: { $0 == 1 ? 0.9 : 0.1 },
            distance: { _, _ in 0.1 },
            threshold: 0.35
        )
        XCTAssertEqual(result.kept, [1])
    }
}

final class DuplicateStarGroupTests: XCTestCase {

    private func distances(_ pairs: [(Int, Int, Float)]) -> (Int, Int) -> Float {
        { a, b in
            pairs.first { ($0.0 == a && $0.1 == b) || ($0.0 == b && $0.1 == a) }?.2 ?? 1.0
        }
    }

    func testEveryDroppedPhotoLooksLikeItsKeptPhoto() {
        // A drifting burst 0…4: neighbours are 0.3 apart, so 0 and 4 differ a
        // lot. Each dropped frame must be within the threshold of its keeper.
        let d: (Int, Int) -> Float = { a, b in Float(abs(a - b)) * 0.3 }
        let result = DuplicateGrouper.dedupe(count: 5, score: { $0 == 2 ? 1 : 0.5 }, distance: d, threshold: 0.5)
        for drop in result.dropped {
            XCTAssertLessThan(d(drop.index, drop.keptRepresentative), 0.5)
        }
        XCTAssertEqual(result.kept, [0, 2, 4], "the best frame stands in for its neighbours only")
    }

    func testBestPhotoGathersItsRepeats() {
        // 1 is the best; 0 and 2 are both close to it but not to each other.
        let result = DuplicateGrouper.dedupe(
            count: 3, score: { $0 == 1 ? 0.9 : 0.5 },
            distance: distances([(0, 1, 0.4), (1, 2, 0.45), (0, 2, 0.8)]), threshold: 0.5)
        XCTAssertEqual(result.kept, [1])
        XCTAssertEqual(result.dropped.map(\.keptRepresentative), [1, 1])
    }

    func testOnlyNeighboursInShootingOrderAreCompared() {
        // Photo 0 and photo 20 look alike (0.4) but were taken an hour apart:
        // a different group photo in the same spot, not a repeat.
        let start = Date(timeIntervalSince1970: 0)
        let dates = (0..<21).map { start.addingTimeInterval(Double($0) * 180) }
        let order = DuplicateGrouper.ShootingOrder(dates: dates, names: dates.map { _ in "x.jpg" })
        let d = distances([(0, 20, 0.4), (0, 1, 0.4)])
        let result = DuplicateGrouper.dedupe(count: 21, score: { $0 == 0 ? 0.9 : 0.5 },
                                             distance: d, order: order, threshold: 0.5)
        XCTAssertEqual(result.dropped, [DuplicateGrouper.Dropped(index: 1, keptRepresentative: 0)])
    }

    func testExactRepeatsAreCaughtAnywhere() {
        let start = Date(timeIntervalSince1970: 0)
        let dates: [Date?] = [start, start.addingTimeInterval(7200)]
        let order = DuplicateGrouper.ShootingOrder(dates: dates, names: ["a.jpg", "b.jpg"])
        let result = DuplicateGrouper.dedupe(count: 2, score: { Double($0) }, distance: { _, _ in 0.1 },
                                             order: order, threshold: 0.5)
        XCTAssertEqual(result.kept, [1])
    }

    func testShootingOrderFallsBackToFileNames() {
        // Undated: "IMG_2" and "IMG_10" are neighbours by name; far apart in the list.
        var names = (0..<20).map { "other\($0).jpg" }
        names[0] = "IMG_2.jpg"
        names[19] = "IMG_10.jpg"
        let order = DuplicateGrouper.ShootingOrder(dates: Array(repeating: nil, count: 20), names: names)
        XCTAssertTrue(order.areNeighbours(0, 19))
    }

    func testShootingOrderRespectsTheWindow() {
        let start = Date(timeIntervalSince1970: 0)
        let dates = (0..<20).map { Optional(start.addingTimeInterval(Double($0))) }
        let order = DuplicateGrouper.ShootingOrder(dates: dates, names: dates.map { _ in "x.jpg" })
        XCTAssertTrue(order.areNeighbours(0, DuplicateGrouper.ShootingOrder.window))
        XCTAssertFalse(order.areNeighbours(0, DuplicateGrouper.ShootingOrder.window + 1))
    }
}

final class SimilarPhotosTests: XCTestCase {
    func testDefaultIsInRange() {
        XCTAssertTrue(SimilarPhotos.range.contains(SimilarPhotos.default))
    }

    func testLegacyLevelsMapIntoTheRange() {
        XCTAssertEqual(SimilarPhotos.legacyThreshold("off"), 0)
        XCTAssertEqual(SimilarPhotos.legacyThreshold("near"), SimilarPhotos.default)
        for level in ["exact", "near", "similar"] {
            XCTAssertTrue(SimilarPhotos.range.contains(SimilarPhotos.legacyThreshold(level)!))
        }
        XCTAssertNil(SimilarPhotos.legacyThreshold("aggressive"))
    }
}

final class DuplicateGrouperKeptCountTests: XCTestCase {
    func testKeptCountMatchesDedupe() {
        // 4 items; items 0&1 are near-duplicates (distance 0.1), others far.
        let scores: [Double] = [0.4, 0.9, 0.5, 0.7]
        let dist: (Int, Int) -> Float = { a, b in (a == 0 && b == 1) || (a == 1 && b == 0) ? 0.1 : 0.9 }
        let kept = DuplicateGrouper.keptCount(count: 4, score: { scores[$0] }, distance: dist, threshold: 0.35)
        let full = DuplicateGrouper.dedupe(count: 4, score: { scores[$0] }, distance: dist, threshold: 0.35)
        XCTAssertEqual(kept, full.kept.count)
        XCTAssertEqual(kept, 3) // 0&1 collapse to one
    }

    func testKeptCountRisesAsThresholdFalls() {
        let dist: (Int, Int) -> Float = { _, _ in 0.3 } // all within 0.35
        let aggressive = DuplicateGrouper.keptCount(count: 5, score: { Double($0) }, distance: dist, threshold: 0.35)
        let lenient = DuplicateGrouper.keptCount(count: 5, score: { Double($0) }, distance: dist, threshold: 0.2)
        XCTAssertLessThan(aggressive, lenient) // higher threshold drops more
    }
}
