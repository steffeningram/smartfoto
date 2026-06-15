import CoreGraphics
import Foundation

// MARK: - CoverGeometry
//
// Pure, testable geometry engine for Blurb cover PDF dimensions.
//
// ### Cover sheet layout (left-to-right reading order)
//
//   ┌──────────────────────────────────────────────────────────────────────────┐
//   │  [outer left]  │  [back panel]  │  [spine]  │  [front panel]  │  [outer right] │
//   └──────────────────────────────────────────────────────────────────────────┘
//
// "Outer left" and "outer right" are:
//   • softcover    — the bleed extension (0.125") on each outer edge
//   • imageWrap    — the wrap allowance (0.75") on each outer edge
//   • dustJacket   — the flap width (≈ 3.5") on each outer edge
//
// Top/bottom outer edges are:
//   • softcover    — bleed (0.125")
//   • imageWrap    — wrap allowance (0.75")
//   • dustJacket   — bleed (0.125")
//
// ### Coordinate system convention
//
// All CoverLayout rects use **TOP-LEFT origin** (y increases downward),
// consistent with PDFExporter's post-CTM-flip drawing space. The PDF
// MediaBox is described in BOTTOM-LEFT origin (the PDF native format);
// CoverLayout.mediaBoxForPDF() converts the sheet size to that system.
//
// The full cover sheet in top-left coords:
//   • (0, 0) = top-left corner of the sheet (including bleed/wrap/flap)
//   • x increases rightward, y increases downward
//
// ### Spine width formula
//
// spineWidthInches = interiorPageCount × paperCaliperInches + coverAllowanceInches
//
// where:
//   • interiorPageCount counts the individual pages (not spreads)
//   • paperCaliperInches is a per-sheet (one side) thickness, so it is
//     effectively the per-page thickness when counting single pages
//   • coverAllowanceInches accounts for board thickness on hardcovers
//
// The caliper values below are APPROXIMATE. Blurb publishes an official
// Cover Spec Calculator at https://www.blurb.com/make/pdf_books
//
// TODO: calibrate against Blurb's official cover spec calculator before
//       production use. These constants are the best public approximations
//       available from Blurb's documentation and community measurements.

// MARK: - Caliper / Allowance Constants

/// Per-page paper caliper in inches (approximate; see TODO above).
enum CoverCaliperConstants {

    // TODO: calibrate against Blurb's official cover spec calculator.
    // These are APPROXIMATE per-page thickness values in inches.

    /// Standard paper: ≈ 0.0032" per page.
    static let standard:      Double = 0.0032

    /// Premium Lustre paper: ≈ 0.0042" per page.
    static let premiumLustre: Double = 0.0042

    /// Premium Matte paper: ≈ 0.0042" per page.
    static let premiumMatte:  Double = 0.0042

    /// Pro Line paper: ≈ 0.0046" per page.
    static let proLine:       Double = 0.0046

    /// Lay Flat paper: ≈ 0.0060" per page.
    static let layFlat:       Double = 0.0060

    // MARK: - Cover Board Allowances

    /// Additional spine allowance for softcover: 0" (no board).
    static let softcoverBoardAllowance:    Double = 0.0

    /// Additional spine allowance for hardcover (imageWrap and dustJacket):
    /// ≈ 0.19" for the binder's boards on both sides of the spine.
    ///
    /// TODO: calibrate against Blurb's official cover spec calculator.
    static let hardcoverBoardAllowance:    Double = 0.19

    // MARK: - Outer Edge Allowances

    /// Softcover bleed on each outer edge: 0.125".
    static let softcoverBleed:             Double = 0.125

    /// Hardcover image-wrap: 0.75" wrap allowance on each outer edge.
    static let imageWrapAllowance:         Double = 0.75

    /// Hardcover dust jacket: ≈ 3.5" flap on each outer left/right edge.
    ///
    /// TODO: calibrate — typical flap is 3"–4"; 3.5" is a common approximation.
    static let dustJacketFlapWidth:        Double = 3.5

    /// Dust jacket: 0.125" bleed on top and bottom outer edges.
    static let dustJacketBleed:            Double = 0.125
}

// MARK: - CoverLayout

/// All geometry for a single-panel cover PDF, in top-left coordinate space (points).
///
/// The struct is immutable and created by `CoverGeometry.layout(for:)`.
///
/// ### Coordinate system
/// All `CGRect` values in this struct are in **top-left origin** PDF drawing space
/// (i.e. after the page-level CTM flip installed by `PDFExporter`-style code):
///   - (0, 0) is the top-left of the full cover sheet (including bleed/wrap/flap)
///   - x increases rightward, y increases downward
///
/// The total sheet size is `sheetSize`, with width = leftOuter + backPanelWidth +
/// spineWidth + frontPanelWidth + rightOuter and height = topOuter + trimHeight + bottomOuter.
struct CoverLayout {

    // MARK: - Sheet dimensions (points)

    /// Full cover sheet size including all outer edges (bleed/wrap/flap), in points.
    /// This is the size of the PDF MediaBox (converted to bottom-left PDF coords
    /// via `mediaBoxRect`).
    let sheetSize: CGSize

    // MARK: - Outer edge widths (points)

    /// Width of the outer-left edge (bleed, wrap, or flap), in points.
    let leftOuterWidth:  CGFloat

    /// Width of the outer-right edge (bleed, wrap, or flap), in points.
    let rightOuterWidth: CGFloat

    /// Height of the top outer edge (bleed or wrap), in points.
    let topOuterHeight:  CGFloat

    /// Height of the bottom outer edge (bleed or wrap), in points.
    let bottomOuterHeight: CGFloat

    // MARK: - Panel dimensions (points)

    /// Width of each cover panel (= trimWidth), in points.
    let panelWidth:  CGFloat

    /// Height of each cover panel (= trimHeight), in points.
    let panelHeight: CGFloat

    /// Width of the spine panel, in points.
    let spineWidth: CGFloat

    // MARK: - Panel rects in top-left coordinate space (points)

    /// The back-cover panel rect (= left panel, trim area only), in top-left coords.
    /// Does NOT include the outer left bleed/wrap/flap.
    let backPanelRect: CGRect

    /// The spine panel rect (center strip), in top-left coords.
    let spinePanelRect: CGRect

    /// The front-cover panel rect (= right panel, trim area only), in top-left coords.
    /// Does NOT include the outer right bleed/wrap/flap.
    let frontPanelRect: CGRect

    // MARK: - Dust-jacket flap rects (nil unless coverType == .hardcoverDustJacket)

    /// The left flap rect for dust-jacket covers, in top-left coords.
    /// This is the region to the left of the back panel.
    let leftFlapRect: CGRect?

    /// The right flap rect for dust-jacket covers, in top-left coords.
    /// This is the region to the right of the front panel.
    let rightFlapRect: CGRect?

    // MARK: - Fold-line x positions (top-left coords, points)

    /// X position of the fold between the outer-left edge and the back panel.
    let leftPanelFoldX: CGFloat

    /// X position of the fold between the back panel and the spine.
    let backSpineFoldX: CGFloat

    /// X position of the fold between the spine and the front panel.
    let frontSpineFoldX: CGFloat

    /// X position of the fold between the front panel and the outer-right edge.
    let rightPanelFoldX: CGFloat

    // MARK: - TrimBox in top-left coords (for PDF box dictionaries)

    /// The TrimBox rect in top-left coords: covers back panel + spine + front panel.
    ///
    /// The TrimBox is the region that will remain after trimming — it excludes
    /// the outer bleed/wrap/flap. For softcover and imageWrap the TrimBox is
    /// contiguous; for dustJacket the flaps are outside this box.
    var trimBoxRect: CGRect {
        CGRect(
            x: leftOuterWidth,
            y: topOuterHeight,
            width: panelWidth + spineWidth + panelWidth,
            height: panelHeight
        )
    }

    // MARK: - PDF MediaBox (bottom-left origin, points)

    /// The MediaBox in the raw PDF bottom-left coordinate system (origin always 0,0).
    ///
    /// When creating the CGPDFContext, pass a `&mediaBox` reference. The exporter
    /// then installs the Y-flip CTM so subsequent drawing uses top-left coords.
    var mediaBoxRect: CGRect {
        CGRect(x: 0, y: 0, width: sheetSize.width, height: sheetSize.height)
    }

    // MARK: - BleedBox in bottom-left coords (PDF native)

    /// The BleedBox in PDF bottom-left coordinates.
    ///
    /// For softcover and dustJacket: equals the MediaBox (bleeds to all edges).
    /// For imageWrap: the wrap IS the bleed (image wraps to the edge), so also
    /// equals the MediaBox.
    var bleedBoxRect: CGRect { mediaBoxRect }

    // MARK: - TrimBox in bottom-left PDF coords (for page-info dictionary)

    /// The TrimBox in PDF bottom-left coordinates, suitable for the per-page
    /// info dictionary (`kCGPDFContextTrimBox`).
    var trimBoxRectForPDF: CGRect {
        // Convert from top-left to bottom-left:
        //   PDF y = sheetHeight − (topLeft_y + rectHeight)
        let pdfY = sheetSize.height - (topOuterHeight + panelHeight)
        return CGRect(
            x: leftOuterWidth,
            y: pdfY,
            width: panelWidth + spineWidth + panelWidth,
            height: panelHeight
        )
    }
}

// MARK: - CoverGeometry

/// Pure, testable cover dimension calculator.
///
/// All computed values are deterministic functions of `BookSpec` and interior
/// page count — no global state.
enum CoverGeometry {

    // MARK: - Interior Page Count

    /// Returns the number of interior pages (individual pages, not spreads)
    /// for the given project's non-cover spreads.
    ///
    /// A "page" here is an individual left or right page within a spread,
    /// which is what determines paper thickness / spine width.
    ///
    /// - Parameter project: The `BookProject` whose spreads are counted.
    /// - Returns: Total interior page count (non-cover spreads × 2).
    static func interiorPageCount(project: BookProject) -> Int {
        let interiorSpreads = project.spreads.filter { !$0.isCover }
        return interiorSpreads.count * 2
    }

    // MARK: - Spine Width

    /// Computes the spine width in inches using the standard Blurb formula.
    ///
    /// **Formula**: `spineWidth = pageCount × caliper + coverAllowance`
    ///
    /// where:
    ///   - `pageCount` is the total number of interior pages (not spreads)
    ///   - `caliper` is the per-page paper thickness (see `CoverCaliperConstants`)
    ///   - `coverAllowance` is the additional board thickness for hardcovers
    ///
    /// All caliper constants are marked TODO-calibrate. The result is clamped
    /// to a minimum of 0.125" to avoid a zero-width spine PDF.
    ///
    /// - Parameters:
    ///   - pageCount:  Number of interior pages (individual leaves, not spreads).
    ///   - paperType:  The paper stock, which determines the per-page caliper.
    ///   - coverType:  The cover style, which determines the cover board allowance.
    /// - Returns: Spine width in inches.
    static func spineWidthInches(
        pageCount: Int,
        paperType: PaperType,
        coverType: CoverType
    ) -> Double {
        let caliper = caliperInches(for: paperType)
        let boardAllowance = coverBoardAllowance(for: coverType)
        let raw = Double(pageCount) * caliper + boardAllowance
        // Clamp to a practical minimum so the spine panel is always renderable.
        return max(raw, 0.125)
    }

    // MARK: - Full Layout

    /// Computes the full `CoverLayout` for a project's cover sheet.
    ///
    /// - Parameters:
    ///   - project:   The `BookProject` providing spec and spread count.
    ///   - pageCount: Override for interior page count; if `nil`, derived from
    ///                `project.spreads`. Useful for testing.
    /// - Returns: A `CoverLayout` with all panel/fold/sheet dimensions in points.
    static func layout(for project: BookProject, pageCount: Int? = nil) -> CoverLayout {
        let spec   = project.spec
        let nPages = pageCount ?? interiorPageCount(project: project)

        let trimW  = spec.trimSize.width           // inches
        let trimH  = spec.trimSize.height           // inches
        let spine  = spineWidthInches(
            pageCount: nPages,
            paperType: spec.paperType,
            coverType: spec.coverType
        )

        return buildLayout(
            trimWidthInches:  trimW,
            trimHeightInches: trimH,
            spineWidthInches: spine,
            coverType:        spec.coverType
        )
    }

    // MARK: - Layout Builder (also useful for tests)

    /// Builds a `CoverLayout` from raw dimension values.
    ///
    /// - Parameters:
    ///   - trimWidthInches:  Trim width of one page panel in inches.
    ///   - trimHeightInches: Trim height of one page panel in inches.
    ///   - spineWidthInches: Computed spine width in inches.
    ///   - coverType:        Cover style — determines outer edge allowances.
    /// - Returns: A fully-populated `CoverLayout` (all values in points, 72 pts/inch).
    static func buildLayout(
        trimWidthInches:  Double,
        trimHeightInches: Double,
        spineWidthInches: Double,
        coverType: CoverType
    ) -> CoverLayout {
        let pts: (Double) -> CGFloat = { CGFloat($0 * 72.0) }

        // Outer edge allowances depend on cover type.
        let leftOuter:   Double   // added to the left edge
        let rightOuter:  Double   // added to the right edge
        let topOuter:    Double   // added to the top edge
        let bottomOuter: Double   // added to the bottom edge
        let hasFlapRects: Bool

        switch coverType {
        case .softcover:
            // Bleed on all four outer edges: 0.125"
            leftOuter   = CoverCaliperConstants.softcoverBleed
            rightOuter  = CoverCaliperConstants.softcoverBleed
            topOuter    = CoverCaliperConstants.softcoverBleed
            bottomOuter = CoverCaliperConstants.softcoverBleed
            hasFlapRects = false

        case .hardcoverImageWrap:
            // Wrap allowance on all four outer edges: 0.75"
            leftOuter   = CoverCaliperConstants.imageWrapAllowance
            rightOuter  = CoverCaliperConstants.imageWrapAllowance
            topOuter    = CoverCaliperConstants.imageWrapAllowance
            bottomOuter = CoverCaliperConstants.imageWrapAllowance
            hasFlapRects = false

        case .hardcoverDustJacket:
            // Left/right: flap width (≈ 3.5"); top/bottom: bleed (0.125")
            leftOuter   = CoverCaliperConstants.dustJacketFlapWidth
            rightOuter  = CoverCaliperConstants.dustJacketFlapWidth
            topOuter    = CoverCaliperConstants.dustJacketBleed
            bottomOuter = CoverCaliperConstants.dustJacketBleed
            hasFlapRects = true
        }

        // Convert everything to points (72 pts / inch).
        let trimWPts   = pts(trimWidthInches)
        let trimHPts   = pts(trimHeightInches)
        let spinePts   = pts(spineWidthInches)
        let leftPts    = pts(leftOuter)
        let rightPts   = pts(rightOuter)
        let topPts     = pts(topOuter)
        let bottomPts  = pts(bottomOuter)

        // Total sheet dimensions (points).
        let totalWidth  = leftPts + trimWPts + spinePts + trimWPts + rightPts
        let totalHeight = topPts  + trimHPts + bottomPts

        // --- Fold-line x positions in top-left coordinate space ---
        //
        // These are the x coordinates of the vertical fold/trim lines:
        //
        //  ← leftPts → ← trimWPts → ← spinePts → ← trimWPts → ← rightPts →
        //  0            leftPts      leftPts+      leftPts+       totalWidth
        //                            trimW         trimW+spine
        //
        let x0 = leftPts                               // left edge of back panel
        let x1 = x0 + trimWPts                        // right edge of back panel / left of spine
        let x2 = x1 + spinePts                        // right edge of spine / left of front panel
        let x3 = x2 + trimWPts                        // right edge of front panel

        // --- Panel rects in top-left coords ---
        //
        // Each panel rect covers the TRIM area only (panelWidth × trimHeight),
        // offset by the outer margin and vertical bleed/wrap.

        let backPanelRect = CGRect(
            x: x0, y: topPts,
            width: trimWPts, height: trimHPts
        )
        let spinePanelRect = CGRect(
            x: x1, y: topPts,
            width: spinePts, height: trimHPts
        )
        let frontPanelRect = CGRect(
            x: x2, y: topPts,
            width: trimWPts, height: trimHPts
        )

        // --- Flap rects (dust jacket only) ---
        let leftFlapRect: CGRect? = hasFlapRects ? CGRect(
            x: 0, y: topPts,
            width: leftPts, height: trimHPts
        ) : nil

        let rightFlapRect: CGRect? = hasFlapRects ? CGRect(
            x: x3, y: topPts,
            width: rightPts, height: trimHPts
        ) : nil

        return CoverLayout(
            sheetSize:         CGSize(width: totalWidth, height: totalHeight),
            leftOuterWidth:    leftPts,
            rightOuterWidth:   rightPts,
            topOuterHeight:    topPts,
            bottomOuterHeight: bottomPts,
            panelWidth:        trimWPts,
            panelHeight:       trimHPts,
            spineWidth:        spinePts,
            backPanelRect:     backPanelRect,
            spinePanelRect:    spinePanelRect,
            frontPanelRect:    frontPanelRect,
            leftFlapRect:      leftFlapRect,
            rightFlapRect:     rightFlapRect,
            leftPanelFoldX:    x0,
            backSpineFoldX:    x1,
            frontSpineFoldX:   x2,
            rightPanelFoldX:   x3
        )
    }

    // MARK: - Private Helpers

    /// Returns the per-page caliper in inches for the given paper type.
    ///
    /// TODO: calibrate against Blurb's official cover spec calculator.
    private static func caliperInches(for paperType: PaperType) -> Double {
        switch paperType {
        case .standard:      return CoverCaliperConstants.standard
        case .premiumLustre: return CoverCaliperConstants.premiumLustre
        case .premiumMatte:  return CoverCaliperConstants.premiumMatte
        case .proLine:       return CoverCaliperConstants.proLine
        case .layFlat:       return CoverCaliperConstants.layFlat
        }
    }

    /// Returns the cover board allowance in inches for the given cover type.
    ///
    /// TODO: calibrate against Blurb's official cover spec calculator.
    private static func coverBoardAllowance(for coverType: CoverType) -> Double {
        switch coverType {
        case .softcover:
            return CoverCaliperConstants.softcoverBoardAllowance
        case .hardcoverImageWrap, .hardcoverDustJacket:
            return CoverCaliperConstants.hardcoverBoardAllowance
        }
    }
}
