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
