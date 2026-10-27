import XCTest
@testable import SmartFoto

final class PageSpacingTests: XCTestCase {

    private let all = LayoutTemplate.builtIn.flatMap { $0.frameRects.map(\.cgRect) }

    func testNormalIsUnchanged() {
        for r in all { XCTAssertEqual(PageSpacing.normal.respaced(r), r) }
    }

    func testFullBleedStaysFullBleed() {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertEqual(PageSpacing.airy.respaced(full), full)
        XCTAssertEqual(PageSpacing.tight.respaced(full), full)
    }

    func testMarginAndGutterTakeTheChosenSpacing() {
        // Side by side: outer edges get the margin, the gap between is the gutter.
        let rects = LayoutTemplate.template(for: LayoutTemplate.twoUpVerticalID)!.frameRects.map(\.cgRect)
            .sorted { $0.minX < $1.minX }
        for spacing in PageSpacing.allCases {
            let r = rects.map(spacing.respaced)
            XCTAssertEqual(r[0].minX, spacing.margin, accuracy: 1e-9)
            XCTAssertEqual(1 - r[1].maxX, spacing.margin, accuracy: 1e-9)
            XCTAssertEqual(r[1].minX - r[0].maxX, spacing.gutter, accuracy: 1e-9, "\(spacing)")
        }
    }

    func testEveryTemplateStaysOnThePageWithoutOverlaps() {
        for template in LayoutTemplate.builtIn {
            for spacing in PageSpacing.allCases {
                let rects = template.frameRects.map { spacing.respaced($0.cgRect) }
                for r in rects {
                    XCTAssertGreaterThan(r.width, 0, template.id)
                    XCTAssertGreaterThan(r.height, 0, template.id)
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).insetBy(dx: -1e-9, dy: -1e-9).contains(r), template.id)
                }
                for i in rects.indices { for j in rects.indices where i < j {
                    XCTAssertFalse(rects[i].insetBy(dx: 1e-9, dy: 1e-9).intersects(rects[j]), "\(template.id) \(spacing)")
                } }
            }
        }
    }

    func testProceduralRectsRespaceToo() {
        let rects = JustifiedRowsLayout.slots(aspects: [1.5, 0.7, 1.0, 1.5, 1.3, 0.8, 1.5], pageAspect: 0.8)
        let airy = rects.map(PageSpacing.airy.respaced)
        XCTAssertEqual(airy.map(\.minX).min()!, PageSpacing.airy.margin, accuracy: 1e-9)
        XCTAssertEqual(airy.map(\.minY).min()!, PageSpacing.airy.margin, accuracy: 1e-9)
    }

    func testSlotRectUsesTheBookSpacing() {
        let page = Page.makeBlank(templateID: LayoutTemplate.twoUpVerticalID)
        XCTAssertEqual(page.normalizedSlotRect(0, spacing: .airy)?.minX ?? 0, PageSpacing.airy.margin, accuracy: 1e-9)
        var project = BookProject.new(spec: BookSpec())
        XCTAssertEqual(project.spacing, .normal, "older books keep today's spacing")
        project.pageSpacing = .tight
        let back = try! JSONDecoder().decode(BookProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(back.spacing, .tight)
    }
}
