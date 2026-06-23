import XCTest
@testable import SmartFoto

final class PhotoAnalyzerTests: XCTestCase {

    func testVectorDistanceIsZeroForIdenticalVectors() {
        let v: [Float] = [0.1, 0.2, 0.3, 0.4]
        XCTAssertEqual(PhotoAnalyzer.vectorDistance(v, v), 0, accuracy: 1e-6)
    }

    func testVectorDistanceIsEuclidean() {
        // (3,4) vs (0,0) → 5.
        XCTAssertEqual(PhotoAnalyzer.vectorDistance([3, 4], [0, 0]), 5, accuracy: 1e-6)
    }

    func testVectorDistanceLargerForMoreDifferentVectors() {
        let base: [Float] = [1, 1, 1]
        let near: [Float] = [1.1, 0.9, 1.0]
        let far: [Float] = [5, 5, 5]
        XCTAssertLessThan(
            PhotoAnalyzer.vectorDistance(base, near),
            PhotoAnalyzer.vectorDistance(base, far)
        )
    }

    func testVectorDistanceIsMaxWhenMissingOrMismatched() {
        XCTAssertEqual(PhotoAnalyzer.vectorDistance(nil, [1, 2]), .greatestFiniteMagnitude)
        XCTAssertEqual(PhotoAnalyzer.vectorDistance([1, 2], nil), .greatestFiniteMagnitude)
        XCTAssertEqual(PhotoAnalyzer.vectorDistance([1, 2, 3], [1, 2]), .greatestFiniteMagnitude)
        XCTAssertEqual(PhotoAnalyzer.vectorDistance([], []), .greatestFiniteMagnitude)
    }

    func testAnalyzeForImportReturnsNeutralScoreWhenBytesUndecodable() {
        // Undecodable bytes must yield a NEUTRAL score (so the asset still clears
        // the quality gate and is placed) — not 0, which would drop it.
        let result = PhotoAnalyzer().analyzeForImport(
            imageData: Data([0x00, 0x01, 0x02, 0x03]), pixelWidth: 100, pixelHeight: 100
        )
        XCTAssertEqual(result.score, 0.5, accuracy: 1e-9)
        XCTAssertNil(result.featurePrint)
        XCTAssertNil(result.focalPoint)
    }
}
