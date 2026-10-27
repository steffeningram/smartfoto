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

final class DuplicateSensitivityTests: XCTestCase {
    func testLevelsAreOrderedAndOffNeverGroups() {
        let thresholds = DuplicateSensitivity.allCases.map(\.threshold)
        XCTAssertEqual(thresholds, thresholds.sorted(), "levels go from strict to loose")
        XCTAssertEqual(DuplicateSensitivity.off.threshold, 0)
        XCTAssertEqual(DuplicateSensitivity.default, .near)
    }

    func testNearestLevelForLegacyThreshold() {
        XCTAssertEqual(DuplicateSensitivity(nearest: 0.35), .near)
        XCTAssertEqual(DuplicateSensitivity(nearest: 0.6), .similar)
        XCTAssertEqual(DuplicateSensitivity(nearest: 0.1), .exact)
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
