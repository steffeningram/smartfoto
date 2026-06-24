import XCTest
import CoreGraphics
@testable import SmartFoto

final class JustifiedRowsLayoutTests: XCTestCase {
    func testOnePerInputAndInBounds() {
        let aspects = [1.5, 0.7, 1.0, 1.3, 0.8, 1.2, 1.0]
        let rects = JustifiedRowsLayout.slots(aspects: aspects, pageAspect: 1.18)
        XCTAssertEqual(rects.count, aspects.count)
        for r in rects {
            XCTAssertGreaterThanOrEqual(r.minX, -1e-9)
            XCTAssertGreaterThanOrEqual(r.minY, -1e-9)
            XCTAssertLessThanOrEqual(r.maxX, 1.0 + 1e-9)
            XCTAssertLessThanOrEqual(r.maxY, 1.0 + 1e-9)
            XCTAssertGreaterThan(r.width, 0)
            XCTAssertGreaterThan(r.height, 0)
        }
    }
    func testSlotsDoNotOverlap() {
        let rects = JustifiedRowsLayout.slots(aspects: Array(repeating: 1.0, count: 9), pageAspect: 1.0)
        for i in rects.indices {
            for j in (i+1)..<rects.count {
                XCTAssertFalse(rects[i].insetBy(dx: 1e-4, dy: 1e-4).intersects(rects[j].insetBy(dx: 1e-4, dy: 1e-4)),
                               "slots \(i) and \(j) overlap")
            }
        }
    }
    func testPortraitGetsTallerSlotThanLandscape() {
        let rects = JustifiedRowsLayout.slots(aspects: [0.6, 1.6], pageAspect: 1.0)
        let a0 = rects[0].width / rects[0].height
        let a1 = rects[1].width / rects[1].height
        XCTAssertLessThan(a0, a1)
    }
    func testEmptyAndSingle() {
        XCTAssertEqual(JustifiedRowsLayout.slots(aspects: [], pageAspect: 1.0).count, 0)
        XCTAssertEqual(JustifiedRowsLayout.slots(aspects: [1.0], pageAspect: 1.0).count, 1)
    }
}
