import Foundation
import CoreGraphics

/// One physical page in the book.
struct Page: Codable, Identifiable {

    // MARK: - Properties

    var id: UUID
    /// The ID of the `LayoutTemplate` that describes where frames sit on this page.
    var templateID: String
    /// Photo frames, one per slot in the layout template.
    var frames: [PhotoFrame]
    /// Floating text boxes placed on top of the page.
    var texts: [TextElement]
    /// Page background.
    var background: BackgroundFill

    // MARK: - Initialiser

    init(id: UUID = UUID(),
         templateID: String = "full-bleed-1up",
         frames: [PhotoFrame] = [],
         texts: [TextElement] = [],
         background: BackgroundFill = .none) {
        self.id = id
        self.templateID = templateID
        self.frames = frames
        self.texts = texts
        self.background = background
    }

    // MARK: - Factory

    /// Creates a blank page using the specified layout template.
    ///
    /// Empty `PhotoFrame` slots are pre-populated for every rect in the template.
    static func blank(templateID: String = LayoutTemplate.fullBleedID) -> Page {
        let frameCount = LayoutTemplate.template(for: templateID)?.frameRects.count ?? 1
        let frames = (0 ..< frameCount).map { index in
            PhotoFrame(slotIndex: index)
        }
        return Page(templateID: templateID, frames: frames)
    }

    /// Alias for `blank(templateID:)` — preferred factory name used by `Spread`.
    static func makeBlank(templateID: String = LayoutTemplate.fullBleedID) -> Page {
        blank(templateID: templateID)
    }
}
