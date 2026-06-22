import XCTest
@testable import SmartFoto

final class SharpnessScorerTests: XCTestCase {

    func testFlatImageHasZeroVariance() {
        let gray = [Double](repeating: 0.5, count: 8 * 8)
        let v = SharpnessScorer.laplacianVariance(gray: gray, width: 8, height: 8)
        XCTAssertEqual(v, 0, accuracy: 1e-9)
    }

    func testCheckerboardHasHighVariance() {
        var gray = [Double](repeating: 0, count: 8 * 8)
        for y in 0..<8 { for x in 0..<8 { gray[y * 8 + x] = (x + y) % 2 == 0 ? 0 : 1 } }
        let v = SharpnessScorer.laplacianVariance(gray: gray, width: 8, height: 8)
        XCTAssertGreaterThan(v, 1.0)
    }

    func testSharperImageScoresHigher() {
        let flat = [Double](repeating: 0.5, count: 8 * 8)
        var edge = [Double](repeating: 0, count: 8 * 8)
        for y in 0..<8 { for x in 0..<8 { edge[y * 8 + x] = x < 4 ? 0 : 1 } }
        XCTAssertLessThan(
            SharpnessScorer.normalized(gray: flat, width: 8, height: 8),
            SharpnessScorer.normalized(gray: edge, width: 8, height: 8)
        )
    }

    func testNormalizedIsBounded() {
        var gray = [Double](repeating: 0, count: 8 * 8)
        for i in gray.indices { gray[i] = i % 2 == 0 ? 0 : 1 }
        let n = SharpnessScorer.normalized(gray: gray, width: 8, height: 8)
        XCTAssertGreaterThanOrEqual(n, 0)
        XCTAssertLessThanOrEqual(n, 1)
    }
}
