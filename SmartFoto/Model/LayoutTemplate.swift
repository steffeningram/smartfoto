import Foundation
import CoreGraphics

/// A named arrangement of photo frame rectangles on a single page.
///
/// All rectangles are expressed in normalised page coordinates where
/// `CGRect(x:0, y:0, width:1, height:1)` fills the entire page.
///
/// // TODO: M4 - Templates will drive automatic frame placement on the canvas
struct LayoutTemplate: Codable, Identifiable {

    // MARK: - Properties

    let id: String
    var name: String
    var category: String
    /// Normalised frame rects in [0, 1] page coordinates.
    var frameRects: [CodableCGRect]
    /// Optional SF Symbol name or asset name used as a thumbnail.
    var thumbnailName: String?

    // MARK: - Initialiser

    init(id: String, name: String, category: String,
         frameRects: [CodableCGRect], thumbnailName: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.frameRects = frameRects
        self.thumbnailName = thumbnailName
    }

    // MARK: - Built-in Template IDs

    static let fullBleedID        = "builtin.fullbleed"
    static let centered1UpID      = "builtin.centered1up"
    static let twoUpHorizontalID  = "builtin.2up_h"
    static let twoUpVerticalID    = "builtin.2up_v"
    static let threeUpID          = "builtin.3up"
    static let fourUpGridID       = "builtin.4up_grid"

    // MARK: - Built-in Template Library

    /// The set of templates that ship with SmartFoto.
    static let builtIn: [LayoutTemplate] = [
        LayoutTemplate(
            id: fullBleedID,
            name: "Full Bleed",
            category: "Single",
            frameRects: [CodableCGRect(CGRect(x: 0, y: 0, width: 1, height: 1))]
        ),
        LayoutTemplate(
            id: centered1UpID,
            name: "Centered",
            category: "Single",
            frameRects: [CodableCGRect(CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9))]
        ),
        LayoutTemplate(
            id: twoUpHorizontalID,
            name: "2-Up Horizontal",
            category: "Two",
            frameRects: [
                CodableCGRect(CGRect(x: 0, y: 0,   width: 1, height: 0.5)),
                CodableCGRect(CGRect(x: 0, y: 0.5, width: 1, height: 0.5))
            ]
        ),
        LayoutTemplate(
            id: twoUpVerticalID,
            name: "2-Up Vertical",
            category: "Two",
            frameRects: [
                CodableCGRect(CGRect(x: 0,   y: 0, width: 0.5, height: 1)),
                CodableCGRect(CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
            ]
        ),
        LayoutTemplate(
            id: threeUpID,
            name: "3-Up",
            category: "Three",
            frameRects: [
                CodableCGRect(CGRect(x: 0,   y: 0,   width: 1,   height: 0.5)),
                CodableCGRect(CGRect(x: 0,   y: 0.5, width: 0.5, height: 0.5)),
                CodableCGRect(CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
            ]
        ),
        LayoutTemplate(
            id: fourUpGridID,
            name: "4-Up Grid",
            category: "Four",
            frameRects: [
                CodableCGRect(CGRect(x: 0,   y: 0,   width: 0.5, height: 0.5)),
                CodableCGRect(CGRect(x: 0.5, y: 0,   width: 0.5, height: 0.5)),
                CodableCGRect(CGRect(x: 0,   y: 0.5, width: 0.5, height: 0.5)),
                CodableCGRect(CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
            ]
        )
    ]

    // MARK: - Lookup

    /// Returns the template with the given `id`, or `nil` if not found.
    static func template(for id: String) -> LayoutTemplate? {
        builtIn.first { $0.id == id }
    }

    /// The natural template for a given photo count (1→full bleed, 2/3/4→grids).
    /// Counts above 4 fall back to the 4-up grid.
    static func template(forPhotoCount count: Int) -> LayoutTemplate {
        let id: String
        switch count {
        case ...1: id = fullBleedID
        case 2:    id = twoUpVerticalID
        case 3:    id = threeUpID
        default:   id = fourUpGridID
        }
        return template(for: id) ?? builtIn[0]
    }

    /// The number of photo slots in this template.
    var slotCount: Int { frameRects.count }

    /// Builds frames for this template, carrying forward existing photo
    /// assignments — and their crop transforms — by slot index. With the
    /// resolution-independent transform model, a preserved transform stays valid
    /// at the new slot's size, so switching layouts keeps each photo's crop.
    func reflowedFrames(from old: [PhotoFrame]) -> [PhotoFrame] {
        frameRects.indices.map { slot in
            let prev = old.first { $0.slotIndex == slot }
            return PhotoFrame(
                slotIndex: slot,
                assetID: prev?.assetID,
                transform: prev?.transform ?? .identity
            )
        }
    }
}

// MARK: - CodableCGRect

/// Codable wrapper for CGRect. CGRect is Codable on Apple platforms but this
/// wrapper makes the encoding explicit and portable.
struct CodableCGRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(_ rect: CGRect) {
        self.x      = rect.origin.x
        self.y      = rect.origin.y
        self.width  = rect.size.width
        self.height = rect.size.height
    }

    var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}
