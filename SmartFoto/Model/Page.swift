import Foundation
import CoreGraphics

/// Which page of a spread the user is currently acting on. Shared selection state
/// between the canvas, the template inspector, and the keyboard layout switcher.
enum PageSide: String, Codable {
    case left, right
}

/// One physical page in the book.
struct Page: Codable, Identifiable {

    // MARK: - Properties

    let id: UUID
    /// The ID of the `LayoutTemplate` that describes where frames sit on this page.
    var templateID: String
    /// Photo frames, one per slot in the layout template.
    var frames: [PhotoFrame]
    /// Floating text boxes placed on top of the page.
    var texts: [TextElement]
    /// Page background.
    var background: BackgroundFill
    /// Per-slot normalized rects for pages whose layout is computed at runtime
    /// (procedural justified-rows) rather than referencing a built-in template.
    /// `nil` for ordinary template-based pages.
    var customFrameRects: [CodableCGRect]?

    // MARK: - Initialiser

    init(id: UUID = UUID(),
         templateID: String = LayoutTemplate.fullBleedID,
         frames: [PhotoFrame] = [],
         texts: [TextElement] = [],
         background: BackgroundFill = .none,
         customFrameRects: [CodableCGRect]? = nil) {
        self.id = id
        self.templateID = templateID
        self.frames = frames
        self.texts = texts
        self.background = background
        self.customFrameRects = customFrameRects
    }

    /// The normalized rect for a slot, with the book's `spacing`: custom rects
    /// (procedural pages) take precedence, otherwise the built-in template's
    /// rect. `nil` if out of range. `spacing` has no default on purpose — the
    /// canvas, previews, preflight and export must all pass the book's.
    func normalizedSlotRect(_ slotIndex: Int, spacing: PageSpacing) -> CGRect? {
        if let custom = customFrameRects, slotIndex >= 0, slotIndex < custom.count {
            return spacing.respaced(custom[slotIndex].cgRect)
        }
        guard let t = LayoutTemplate.template(for: templateID),
              slotIndex >= 0, slotIndex < t.frameRects.count else { return nil }
        return spacing.respaced(t.frameRects[slotIndex].cgRect)
    }

    // MARK: - Factory

    /// Creates a blank page using the full-bleed layout template.
    ///
    /// // TODO: M4 - Canvas editing will populate frames from template layout
    /// and support interactive drag/crop/reorder of PhotoFrames
    static func makeBlank(templateID: String = LayoutTemplate.fullBleedID) -> Page {
        let frameCount = LayoutTemplate.template(for: templateID)?.frameRects.count ?? 1
        let frames = (0 ..< frameCount).map { index in
            PhotoFrame.makeEmpty(slotIndex: index)
        }
        return Page(templateID: templateID, frames: frames)
    }

    /// A copy of this page with fresh IDs for the page, its frames, and its text
    /// boxes, so a duplicated spread never shares identity (selection, SwiftUI
    /// identity) with its original.
    func duplicated() -> Page {
        Page(templateID: templateID,
             frames: frames.map { PhotoFrame(slotIndex: $0.slotIndex, assetID: $0.assetID, transform: $0.transform) },
             texts: texts.map { t in
                 TextElement(string: t.string, fontName: t.fontName, fontSize: t.fontSize,
                             colorHex: t.colorHex, rect: t.rect, alignment: t.alignment)
             },
             background: background,
             customFrameRects: customFrameRects)
    }

    // MARK: - Derived

    /// Number of frames that actually hold a photo (used to choose count-matched
    /// layout alternatives when cycling templates).
    var photoCount: Int {
        frames.filter { $0.assetID != nil }.count
    }

    // MARK: - Layout

    /// Switches this page to `template`, carrying existing photo assignments and
    /// their crop transforms forward by slot via `LayoutTemplate.reflowedFrames`.
    mutating func applyTemplate(_ template: LayoutTemplate) {
        let old = frames
        templateID = template.id
        frames = template.reflowedFrames(from: old)
        // Custom rects (procedural pages) take precedence in `normalizedSlotRect`,
        // so they must go or the new template would never be shown.
        customFrameRects = nil
    }
}
