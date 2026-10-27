import XCTest
import CoreGraphics
@testable import SmartFoto

final class PageSlotRectTests: XCTestCase {
    func testCustomRectsTakePrecedence() {
        var page = Page.makeBlank(templateID: LayoutTemplate.fullBleedID)
        page.frames = [PhotoFrame(slotIndex: 0), PhotoFrame(slotIndex: 1)]
        page.customFrameRects = [CodableCGRect(CGRect(x: 0, y: 0, width: 0.5, height: 1)),
                                 CodableCGRect(CGRect(x: 0.5, y: 0, width: 0.5, height: 1))]
        XCTAssertEqual(page.normalizedSlotRect(0, spacing: .normal), CGRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(page.normalizedSlotRect(1, spacing: .normal), CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
    }

    func testApplyTemplateClearsCustomRects() {
        // A procedural (auto-built) page switched to a built-in layout must show
        // that layout, not keep rendering its old custom rects.
        var page = Page(templateID: "procedural.justified.2",
                        frames: [PhotoFrame(slotIndex: 0), PhotoFrame(slotIndex: 1)],
                        customFrameRects: [CodableCGRect(CGRect(x: 0, y: 0, width: 0.3, height: 1)),
                                           CodableCGRect(CGRect(x: 0.3, y: 0, width: 0.7, height: 1))])
        let template = LayoutTemplate.template(for: LayoutTemplate.twoUpHorizontalID)!
        page.applyTemplate(template)
        XCTAssertNil(page.customFrameRects)
        XCTAssertEqual(page.normalizedSlotRect(1, spacing: .normal), template.frameRects[1].cgRect)
    }

    func testDuplicatedPageHasFreshIDsAndSameContent() {
        var page = Page.makeBlank(templateID: LayoutTemplate.twoUpVerticalID)
        page.frames[0].assetID = UUID()
        page.frames[0].transform = PhotoTransform(scale: 1.5, offsetX: 0.2)
        page.texts = [TextElement(string: "Caption")]
        let copy = page.duplicated()
        XCTAssertNotEqual(copy.id, page.id)
        XCTAssertTrue(zip(copy.frames, page.frames).allSatisfy { $0.id != $1.id })
        XCTAssertNotEqual(copy.texts[0].id, page.texts[0].id)
        XCTAssertEqual(copy.templateID, page.templateID)
        XCTAssertEqual(copy.frames.map(\.assetID), page.frames.map(\.assetID))
        XCTAssertEqual(copy.frames.map(\.transform), page.frames.map(\.transform))
        XCTAssertEqual(copy.texts[0].string, "Caption")
    }

    func testFallsBackToTemplateWhenNoCustomRects() {
        let page = Page.makeBlank(templateID: LayoutTemplate.fullBleedID)
        XCTAssertEqual(page.normalizedSlotRect(0, spacing: .normal),
                       LayoutTemplate.template(for: LayoutTemplate.fullBleedID)!.frameRects[0].cgRect)
        XCTAssertNil(page.normalizedSlotRect(99, spacing: .normal))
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
