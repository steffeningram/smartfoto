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

    // MARK: - With an aesthetics score (analysis v2)

    func testAestheticsDominatesOrderingWhenPresent() {
        // A soft-focus detail shot the model rates well must beat a crisp but
        // poorly composed one (Laplacian sharpness reads bokeh as blur).
        var detail = metrics(sharpness: 0.2)
        detail.aesthetic = 0.7
        var dull = metrics(sharpness: 0.6)
        dull.aesthetic = -0.6
        XCTAssertGreaterThan(PhotoScoring.composite(detail), PhotoScoring.composite(dull))
    }

    func testWithoutAestheticsScoreIsUnchanged() {
        // macOS 14 / older analysis: the v1 formula, bit for bit.
        let m = metrics(sharpness: 0.5, faceCount: 1, faceAreaFraction: 0.15,
                        saliencyCoverage: 0.4, megapixels: 12)
        XCTAssertEqual(PhotoScoring.composite(m), 0.45 * 0.5 + 0.25 * 0.7 + 0.15 * 1 + 0.15 * 1, accuracy: 1e-9)
    }

    func testBlurredOrdinaryPhotoStaysAboveQualityGate() {
        // Aesthetics marks down motion blur, but it must not push an otherwise
        // ordinary photo below the default gate on its own.
        var m = metrics(sharpness: 0.4, faceCount: 1, faceAreaFraction: 0.05)
        m.aesthetic = -0.95
        XCTAssertGreaterThan(PhotoScoring.composite(m), AutoLayoutOptions.default.minQualityScore)
    }
}
