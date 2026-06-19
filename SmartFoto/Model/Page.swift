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

    // MARK: - Initialiser

    init(id: UUID = UUID(),
         templateID: String = LayoutTemplate.fullBleedID,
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
    }
}
