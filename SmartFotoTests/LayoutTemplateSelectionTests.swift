import XCTest
import CoreGraphics
@testable import SmartFoto

final class LayoutTemplateSelectionTests: XCTestCase {
    // On a square page, two portraits should pick a layout of two tall slots,
    // not two wide stacked slots.
    func testTwoPortraitsPicksPortraitSlots() {
        let t = LayoutTemplate.template(forPhotoCount: 2,
                                        orientations: [.portrait, .portrait], pageAspect: 1.0)
        let sig = PhotoOrientation.signature(t.frameRects.map { $0.cgRect }, pageAspect: 1.0)
        XCTAssertEqual(sig, [.portrait, .portrait])
    }

    func testTwoLandscapesPicksLandscapeSlots() {
        let t = LayoutTemplate.template(forPhotoCount: 2,
                                        orientations: [.landscape, .landscape], pageAspect: 1.0)
        let sig = PhotoOrientation.signature(t.frameRects.map { $0.cgRect }, pageAspect: 1.0)
        XCTAssertEqual(sig, [.landscape, .landscape])
    }

    func testCountMatchesAlways() {
        for n in 1...4 {
            let t = LayoutTemplate.template(forPhotoCount: n,
                                            orientations: Array(repeating: .portrait, count: n),
                                            pageAspect: 1.18)
            XCTAssertEqual(t.slotCount, n)
        }
    }
}
