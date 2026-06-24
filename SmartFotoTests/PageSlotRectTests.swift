import XCTest
import CoreGraphics
@testable import SmartFoto

final class PageSlotRectTests: XCTestCase {
    func testCustomRectsTakePrecedence() {
        var page = Page.makeBlank(templateID: LayoutTemplate.fullBleedID)
        page.frames = [PhotoFrame(slotIndex: 0), PhotoFrame(slotIndex: 1)]
        page.customFrameRects = [CodableCGRect(CGRect(x: 0, y: 0, width: 0.5, height: 1)),
                                 CodableCGRect(CGRect(x: 0.5, y: 0, width: 0.5, height: 1))]
        XCTAssertEqual(page.normalizedSlotRect(0), CGRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(page.normalizedSlotRect(1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
    }

    func testFallsBackToTemplateWhenNoCustomRects() {
        let page = Page.makeBlank(templateID: LayoutTemplate.fullBleedID)
        XCTAssertEqual(page.normalizedSlotRect(0),
                       LayoutTemplate.template(for: LayoutTemplate.fullBleedID)!.frameRects[0].cgRect)
        XCTAssertNil(page.normalizedSlotRect(99))
    }

    func testPageWithoutCustomRectsRoundTripsNil() throws {
        // A page that never set customFrameRects must decode with it nil (the new
        // optional field doesn't break existing documents).
        let page = Page.makeBlank(templateID: LayoutTemplate.fullBleedID)
        let data = try JSONEncoder().encode(page)
        let back = try JSONDecoder().decode(Page.self, from: data)
        XCTAssertNil(back.customFrameRects)
    }
}
