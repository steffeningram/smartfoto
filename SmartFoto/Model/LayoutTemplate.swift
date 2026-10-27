import Foundation
import CoreGraphics

/// A named arrangement of photo frame rectangles on a single page.
///
/// All rectangles are expressed in normalised page coordinates where
/// `CGRect(x:0, y:0, width:1, height:1)` fills the entire page.
///
/// ### Margins & gutters
/// Multi-photo templates are authored as edge-to-edge "raw" tiling rects and
/// then passed through `tiled(_:)`, which insets every cell so photos sit inside
/// a clean page margin with a consistent gutter between neighbours. This keeps
/// the template definitions readable (just a grid) while giving every layout the
/// same modern, airy spacing. `Full Bleed` is the deliberate exception — it is
/// authored raw so the photo truly bleeds to the page edge.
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

    // 1 photo
    static let fullBleedID       = "builtin.fullbleed"
    static let centered1UpID     = "builtin.centered1up"
    // 2 photos
    static let twoUpVerticalID   = "builtin.2up_v"
    static let twoUpHorizontalID = "builtin.2up_h"
    static let twoUpBigLeftID    = "builtin.2up_bigleft"
    // 3 photos
    static let threeUpID         = "builtin.3up"
    static let threeColumnsID    = "builtin.3col"
    static let threeRowsID       = "builtin.3row"
    static let threeBigLeftID    = "builtin.3up_bigleft"
    // 4 photos
    static let fourUpGridID      = "builtin.4up_grid"
    static let fourColumnsID     = "builtin.4col"
    static let fourRowsID        = "builtin.4row"
    static let fourBigLeftID     = "builtin.4up_bigleft"
    static let fourHeroTopID     = "builtin.4up_herotop"
    // 5 photos
    static let fiveHeroID        = "builtin.5up_hero"
    static let fiveTwoThreeID    = "builtin.5up_2_3"
    static let fiveColumnsID     = "builtin.5col"
    // 6 photos
    static let sixGridID         = "builtin.6up_3x2"
    static let sixTallID         = "builtin.6up_2x3"
    static let sixHeroID         = "builtin.6up_hero"
    // 7 photos
    static let sevenID           = "builtin.7up_3_4"
    static let sevenHeroID       = "builtin.7up_hero"
    // 8 photos
    static let eightGridID       = "builtin.8up_4x2"
    static let eightTallID       = "builtin.8up_2x4"
    // 9 photos
    static let nineGridID        = "builtin.9up_3x3"
    // 10 photos
    static let tenGridID         = "builtin.10up_5x2"
    static let tenTallID         = "builtin.10up_2x5"
    // 11 photos
    static let elevenID          = "builtin.11up"
    // 12 photos
    static let twelveGridID      = "builtin.12up_4x3"
    static let twelveTallID      = "builtin.12up_3x4"
    // 13 photos
    static let thirteenID        = "builtin.13up"
    // 14 photos
    static let fourteenID        = "builtin.14up"
    // 15 photos
    static let fifteenGridID     = "builtin.15up_5x3"
    // 16 photos
    static let sixteenGridID     = "builtin.16up_4x4"

    // MARK: - Spacing

    /// Page margin (page edge → outer photos), in normalised page units.
    static let defaultMargin: Double = 0.045
    /// Gutter between two adjacent photos, in normalised page units.
    static let defaultGutter: Double = 0.028

    // MARK: - Built-in Template Library

    /// The set of templates that ship with SmartFoto, ordered by photo count.
    static let builtIn: [LayoutTemplate] = [
        // 1 photo --------------------------------------------------------------
        LayoutTemplate(id: fullBleedID, name: "Full Bleed", category: "1 Photo",
            frameRects: [CodableCGRect(CGRect(x: 0, y: 0, width: 1, height: 1))]),
        LayoutTemplate(id: centered1UpID, name: "Centered", category: "1 Photo",
            frameRects: tiled([CGRect(x: 0, y: 0, width: 1, height: 1)])),

        // 2 photos -------------------------------------------------------------
        LayoutTemplate(id: twoUpVerticalID, name: "2 · Side by Side", category: "2 Photos",
            frameRects: tiled(grid(2, 1))),
        LayoutTemplate(id: twoUpHorizontalID, name: "2 · Stacked", category: "2 Photos",
            frameRects: tiled(grid(1, 2))),
        LayoutTemplate(id: twoUpBigLeftID, name: "2 · Big Left", category: "2 Photos",
            frameRects: tiled([CGRect(x: 0,    y: 0, width: 0.64, height: 1),
                               CGRect(x: 0.64, y: 0, width: 0.36, height: 1)])),

        // 3 photos -------------------------------------------------------------
        LayoutTemplate(id: threeUpID, name: "3 · Feature Top", category: "3 Photos",
            frameRects: tiled([CGRect(x: 0,   y: 0,    width: 1,   height: 0.55),
                               CGRect(x: 0,   y: 0.55, width: 0.5, height: 0.45),
                               CGRect(x: 0.5, y: 0.55, width: 0.5, height: 0.45)])),
        LayoutTemplate(id: threeColumnsID, name: "3 · Columns", category: "3 Photos",
            frameRects: tiled(grid(3, 1))),
        LayoutTemplate(id: threeRowsID, name: "3 · Rows", category: "3 Photos",
            frameRects: tiled(grid(1, 3))),
        LayoutTemplate(id: threeBigLeftID, name: "3 · Feature Left", category: "3 Photos",
            frameRects: tiled(heroLeft(0.6, count: 2))),

        // 4 photos -------------------------------------------------------------
        LayoutTemplate(id: fourUpGridID, name: "4 · Grid", category: "4 Photos",
            frameRects: tiled(grid(2, 2))),
        LayoutTemplate(id: fourColumnsID, name: "4 · Columns", category: "4 Photos",
            frameRects: tiled(grid(4, 1))),
        LayoutTemplate(id: fourRowsID, name: "4 · Rows", category: "4 Photos",
            frameRects: tiled(grid(1, 4))),
        LayoutTemplate(id: fourBigLeftID, name: "4 · Feature Left", category: "4 Photos",
            frameRects: tiled(heroLeft(0.6, count: 3))),
        LayoutTemplate(id: fourHeroTopID, name: "4 · Feature Top", category: "4 Photos",
            frameRects: tiled(heroTop(0.6, count: 3))),

        // 5 photos -------------------------------------------------------------
        LayoutTemplate(id: fiveHeroID, name: "5 · Feature Left", category: "5 Photos",
            frameRects: tiled(heroLeftGrid(0.55, cols: 2, rows: 2))),
        LayoutTemplate(id: fiveTwoThreeID, name: "5 · 2 over 3", category: "5 Photos",
            frameRects: tiled(rowsLayout([2, 3]))),
        LayoutTemplate(id: fiveColumnsID, name: "5 · Columns", category: "5 Photos",
            frameRects: tiled(grid(5, 1))),

        // 6 photos -------------------------------------------------------------
        LayoutTemplate(id: sixGridID, name: "6 · Grid", category: "6 Photos",
            frameRects: tiled(grid(3, 2))),
        LayoutTemplate(id: sixTallID, name: "6 · Tall Grid", category: "6 Photos",
            frameRects: tiled(grid(2, 3))),
        LayoutTemplate(id: sixHeroID, name: "6 · Feature Left", category: "6 Photos",
            frameRects: tiled(heroLeftGrid(0.5, cols: 1, rows: 5))),

        // 7 photos -------------------------------------------------------------
        LayoutTemplate(id: sevenID, name: "7 · 3 over 4", category: "7 Photos",
            frameRects: tiled(rowsLayout([3, 4]))),
        LayoutTemplate(id: sevenHeroID, name: "7 · Feature Left", category: "7 Photos",
            frameRects: tiled(heroLeftGrid(0.5, cols: 2, rows: 3))),

        // 8 photos -------------------------------------------------------------
        LayoutTemplate(id: eightGridID, name: "8 · Grid", category: "8 Photos",
            frameRects: tiled(grid(4, 2))),
        LayoutTemplate(id: eightTallID, name: "8 · Tall Grid", category: "8 Photos",
            frameRects: tiled(grid(2, 4))),

        // 9 photos -------------------------------------------------------------
        LayoutTemplate(id: nineGridID, name: "9 · Grid", category: "9 Photos",
            frameRects: tiled(grid(3, 3))),

        // 10 photos ------------------------------------------------------------
        LayoutTemplate(id: tenGridID, name: "10 · Grid", category: "10 Photos",
            frameRects: tiled(grid(5, 2))),
        LayoutTemplate(id: tenTallID, name: "10 · Tall Grid", category: "10 Photos",
            frameRects: tiled(grid(2, 5))),

        // 11 photos ------------------------------------------------------------
        LayoutTemplate(id: elevenID, name: "11 · Mosaic", category: "11 Photos",
            frameRects: tiled(rowsLayout([4, 3, 4]))),

        // 12 photos ------------------------------------------------------------
        LayoutTemplate(id: twelveGridID, name: "12 · Grid", category: "12 Photos",
            frameRects: tiled(grid(4, 3))),
        LayoutTemplate(id: twelveTallID, name: "12 · Tall Grid", category: "12 Photos",
            frameRects: tiled(grid(3, 4))),

        // 13 photos ------------------------------------------------------------
        LayoutTemplate(id: thirteenID, name: "13 · Mosaic", category: "13 Photos",
            frameRects: tiled(rowsLayout([4, 5, 4]))),

        // 14 photos ------------------------------------------------------------
        LayoutTemplate(id: fourteenID, name: "14 · Mosaic", category: "14 Photos",
            frameRects: tiled(rowsLayout([5, 4, 5]))),

        // 15 photos ------------------------------------------------------------
        LayoutTemplate(id: fifteenGridID, name: "15 · Grid", category: "15 Photos",
            frameRects: tiled(grid(5, 3))),

        // 16 photos ------------------------------------------------------------
        LayoutTemplate(id: sixteenGridID, name: "16 · Grid", category: "16 Photos",
            frameRects: tiled(grid(4, 4)))
    ]

    // MARK: - Layout Builders

    /// Insets each raw tiling rect so photos sit inside a clean page margin with a
    /// consistent gutter between neighbours: an edge that touches the page gets
    /// `margin`; an interior edge gets half the `gutter`, so two adjacent cells
    /// together leave exactly one full gutter between them.
    private static func tiled(_ raw: [CGRect],
                              margin: Double = defaultMargin,
                              gutter: Double = defaultGutter) -> [CodableCGRect] {
        let eps = 1e-6
        let half = gutter / 2
        return raw.map { r in
            let left   = r.minX <= eps     ? margin : half
            let top    = r.minY <= eps     ? margin : half
            let right  = r.maxX >= 1 - eps ? margin : half
            let bottom = r.maxY >= 1 - eps ? margin : half
            return CodableCGRect(CGRect(
                x: r.minX + left,
                y: r.minY + top,
                width:  max(0.0001, r.width  - left - right),
                height: max(0.0001, r.height - top - bottom)
            ))
        }
    }

    /// A uniform `cols × rows` grid of raw tiling rects (row-major).
    private static func grid(_ cols: Int, _ rows: Int) -> [CGRect] {
        rowsLayout(Array(repeating: cols, count: rows))
    }

    /// Rows of equal height, each split into the given number of equal columns.
    /// Drives both regular grids and irregular mosaics (e.g. `[4, 5, 4]`).
    private static func rowsLayout(_ columnsPerRow: [Int]) -> [CGRect] {
        var rects: [CGRect] = []
        let rowCount = max(1, columnsPerRow.count)
        let h = 1.0 / Double(rowCount)
        for (i, cols) in columnsPerRow.enumerated() {
            let c = max(1, cols)
            let w = 1.0 / Double(c)
            for col in 0..<c {
                rects.append(CGRect(x: Double(col) * w, y: Double(i) * h, width: w, height: h))
            }
        }
        return rects
    }

    /// A full-height feature photo on the left occupying `leftWidth`, with `count`
    /// equal photos stacked in a single column on the right.
    private static func heroLeft(_ leftWidth: Double, count: Int) -> [CGRect] {
        var rects = [CGRect(x: 0, y: 0, width: leftWidth, height: 1)]
        let n = max(1, count)
        let h = 1.0 / Double(n)
        for i in 0..<n {
            rects.append(CGRect(x: leftWidth, y: Double(i) * h,
                                width: 1 - leftWidth, height: h))
        }
        return rects
    }

    /// A full-width feature photo on top occupying `topHeight`, with `count` equal
    /// photos in a single row beneath.
    private static func heroTop(_ topHeight: Double, count: Int) -> [CGRect] {
        var rects = [CGRect(x: 0, y: 0, width: 1, height: topHeight)]
        let n = max(1, count)
        let w = 1.0 / Double(n)
        for i in 0..<n {
            rects.append(CGRect(x: Double(i) * w, y: topHeight,
                                width: w, height: 1 - topHeight))
        }
        return rects
    }

    /// A full-height feature photo on the left, with a `cols × rows` grid filling
    /// the remaining width on the right (feature is slot 0, grid is row-major).
    private static func heroLeftGrid(_ leftWidth: Double, cols: Int, rows: Int) -> [CGRect] {
        var rects = [CGRect(x: 0, y: 0, width: leftWidth, height: 1)]
        let c = max(1, cols), r = max(1, rows)
        let cw = (1 - leftWidth) / Double(c)
        let ch = 1.0 / Double(r)
        for row in 0..<r {
            for col in 0..<c {
                rects.append(CGRect(x: leftWidth + Double(col) * cw,
                                    y: Double(row) * ch,
                                    width: cw, height: ch))
            }
        }
        return rects
    }

    // MARK: - Lookup

    /// Returns the template with the given `id`, or `nil` if not found.
    static func template(for id: String) -> LayoutTemplate? {
        builtIn.first { $0.id == id }
    }

    /// The natural template for a given photo count (1…16). Counts above 16 fall
    /// back to the 16-up grid; the auto-arrange flow caps placement at 16.
    static func template(forPhotoCount count: Int) -> LayoutTemplate {
        let id: String
        switch count {
        case ...1: id = fullBleedID
        case 2:    id = twoUpVerticalID
        case 3:    id = threeUpID
        case 4:    id = fourUpGridID
        case 5:    id = fiveHeroID
        case 6:    id = sixGridID
        case 7:    id = sevenID
        case 8:    id = eightGridID
        case 9:    id = nineGridID
        case 10:   id = tenGridID
        case 11:   id = elevenID
        case 12:   id = twelveGridID
        case 13:   id = thirteenID
        case 14:   id = fourteenID
        case 15:   id = fifteenGridID
        default:   id = sixteenGridID
        }
        return template(for: id) ?? builtIn[0]
    }

    /// Orientation-aware template choice: among templates whose slot count equals
    /// `orientations.count`, pick the one whose slot orientations (on a page of
    /// `pageAspect`) best match the page's photo orientations. Ties fall back to
    /// the count-default template for stability. When `avoiding` names one of
    /// the best-matching templates (e.g. the previous page's), another equally
    /// good one is preferred, so a run of similar pages isn't one layout over
    /// and over; a worse fit is never chosen for variety.
    static func template(forPhotoCount count: Int,
                         orientations: [PhotoOrientation],
                         pageAspect: Double,
                         avoiding avoidID: String? = nil) -> LayoutTemplate {
        let slots = max(1, count)
        let candidates = builtIn.filter { $0.slotCount == slots }
        guard candidates.count > 1 else { return template(forPhotoCount: slots) }

        let want = orientations.sorted { $0.rank < $1.rank }
        func score(_ t: LayoutTemplate) -> Int {
            let have = PhotoOrientation.signature(t.frameRects.map { $0.cgRect }, pageAspect: pageAspect)
                .sorted { $0.rank < $1.rank }
            return zip(want, have).reduce(0) { $0 + ($1.0 == $1.1 ? 1 : 0) }
        }
        let def = template(forPhotoCount: slots)
        let bestScore = candidates.map(score).max() ?? 0
        // Best fits, the count default first when it is one of them.
        let ties = candidates.filter { score($0) == bestScore }
        let best = ties.filter { $0.id == def.id } + ties.filter { $0.id != def.id }
        return best.first { $0.id != avoidID } ?? best.first ?? def
    }

    /// Returns the next/previous template among those whose slot count matches the
    /// given photo count, advancing by `step` (e.g. +1 / -1) with wraparound. Used
    /// by the ↑/↓ keyboard layout switcher so cycling never drops a photo. If there
    /// is no other candidate for the count, the current template is returned.
    static func cycle(fromID id: String, photoCount: Int, by step: Int) -> LayoutTemplate {
        let slots = max(1, photoCount)
        let candidates = builtIn.filter { $0.slotCount == slots }
        guard !candidates.isEmpty else {
            return template(for: id) ?? template(forPhotoCount: slots)
        }
        let current = candidates.firstIndex { $0.id == id } ?? 0
        let count = candidates.count
        // Swift's % can be negative; normalise into 0..<count.
        let next = ((current + step) % count + count) % count
        return candidates[next]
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
