import XCTest
@testable import SmartFoto

final class PhotoScoringTests: XCTestCase {

    private func metrics(
        sharpness: Double = 0.5, faceCount: Int = 0, faceAreaFraction: Double = 0,
        saliencyCoverage: Double = 0.3, megapixels: Double = 12
    ) -> PhotoMetrics {
        PhotoMetrics(sharpness: sharpness, faceCount: faceCount,
                     faceAreaFraction: faceAreaFraction,
                     saliencyCoverage: saliencyCoverage, megapixels: megapixels)
    }

    func testScoreIsBetweenZeroAndOne() {
        let s = PhotoScoring.composite(metrics())
        XCTAssertGreaterThanOrEqual(s, 0)
        XCTAssertLessThanOrEqual(s, 1)
    }

    func testSharperPhotoScoresHigher() {
        let blurry = PhotoScoring.composite(metrics(sharpness: 0.1))
        let sharp = PhotoScoring.composite(metrics(sharpness: 0.9))
        XCTAssertGreaterThan(sharp, blurry)
    }

    func testFacePresenceBoostsScore() {
        let noFace = PhotoScoring.composite(metrics(faceCount: 0, faceAreaFraction: 0))
        let withFace = PhotoScoring.composite(metrics(faceCount: 1, faceAreaFraction: 0.15))
        XCTAssertGreaterThan(withFace, noFace)
    }

    func testLowResolutionReducesScore() {
        let lowRes = PhotoScoring.composite(metrics(megapixels: 0.3))
        let hiRes = PhotoScoring.composite(metrics(megapixels: 24))
        XCTAssertGreaterThan(hiRes, lowRes)
    }
}
