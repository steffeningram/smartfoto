import XCTest
import CoreGraphics
@testable import SmartFoto

final class PhotoOrientationTests: XCTestCase {
    func testClassify() {
        XCTAssertEqual(PhotoOrientation.classify(aspect: 0.66), .portrait)
        XCTAssertEqual(PhotoOrientation.classify(aspect: 1.5), .landscape)
        XCTAssertEqual(PhotoOrientation.classify(aspect: 1.0), .square)
        XCTAssertEqual(PhotoOrientation.classify(aspect: 1.05), .square)
    }
    func testSlotAspectUsesPageAspect() {
        let r = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        XCTAssertEqual(PhotoOrientation.slotAspect(r, pageAspect: 2.0), 2.0, accuracy: 1e-9)
    }
    func testSignature() {
        let rects = [CGRect(x: 0, y: 0, width: 0.25, height: 1),        // tall → portrait
                     CGRect(x: 0.25, y: 0, width: 0.75, height: 0.25)]  // wide & short → landscape
        XCTAssertEqual(PhotoOrientation.signature(rects, pageAspect: 1.0), [.portrait, .landscape])
    }
}
