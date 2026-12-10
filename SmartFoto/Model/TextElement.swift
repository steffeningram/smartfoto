import Foundation
import CoreGraphics

/// Alignment of text within a `TextElement`.
enum TextAlignmentValue: String, Codable, CaseIterable {
    case leading
    case center
    case trailing
}

/// A floating text box on a page, with position and style information.
///
/// Rendered on the canvas and in export. There is no authoring UI: text editing is
/// out of scope by decision (see ROADMAP.md).
struct TextElement: Codable, Identifiable {

    // MARK: - Properties

    let id: UUID
    /// The displayed string.
    var string: String
    /// PostScript / system font name.
    var fontName: String
    /// Point size at 1× (will be scaled by the page render size).
    var fontSize: Double
    /// CSS-style hex colour string, e.g. `"#000000"`.
    var colorHex: String
    /// Bounding rectangle in normalised page coordinates (0…1 on each axis).
    var rect: CodableCGRect
    /// Horizontal alignment of the text within `rect`.
    var alignment: TextAlignmentValue

    // MARK: - Initialiser

    init(id: UUID = UUID(),
         string: String = "",
         fontName: String = "Helvetica Neue",
         fontSize: Double = 14,
         colorHex: String = "#000000",
         rect: CodableCGRect = CodableCGRect(CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.1)),
         alignment: TextAlignmentValue = .leading) {
        self.id = id
        self.string = string
        self.fontName = fontName
        self.fontSize = fontSize
        self.colorHex = colorHex
        self.rect = rect
        self.alignment = alignment
    }
}
