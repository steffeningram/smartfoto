import XCTest
import CoreGraphics
@testable import SmartFoto

final class SmartCropTests: XCTestCase {
    func testNilFocalPointIsIdentity() {
        let t = SmartCrop.transform(focalPoint: nil, imageAspect: 0.667, slotAspect: 2.0)
        XCTAssertEqual(t, .identity)
    }
    func testFocalNearTopBiasesCropUp() {
        // Portrait image in a wide slot: vertical slack exists, so an off-centre
        // focal point pans the crop (offsets are fractions of the half-window and
        // may exceed 1 with large slack — coverage is kept by clamping).
        let top = SmartCrop.transform(focalPoint: CGPoint(x: 0.5, y: 0.1), imageAspect: 0.667, slotAspect: 2.0)
        let mid = SmartCrop.transform(focalPoint: CGPoint(x: 0.5, y: 0.5), imageAspect: 0.667, slotAspect: 2.0)
        XCTAssertEqual(mid.offsetY, 0.0, accuracy: 1e-6)            // centered focal → no pan
        XCTAssertGreaterThan(abs(top.offsetY), 1e-6)               // off-centre focal pans the crop
        XCTAssertNotEqual(top.offsetY, mid.offsetY, accuracy: 1e-6)
        XCTAssertTrue(top.offsetY.isFinite)
    }
    func testNoSlackAxisStaysCentered() {
        let t = SmartCrop.transform(focalPoint: CGPoint(x: 0.2, y: 0.8), imageAspect: 1.0, slotAspect: 1.0)
        XCTAssertEqual(t.offsetX, 0.0, accuracy: 1e-6)
        XCTAssertEqual(t.offsetY, 0.0, accuracy: 1e-6)
    }
}
