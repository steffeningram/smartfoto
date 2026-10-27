import CoreGraphics
import CoreText
import Foundation
import ImageIO

// MARK: - PDFExporter
//
// Renders a SmartFoto BookProject to a single multi-page PDF/X-3 file.
//
// ### Page ordering
// Each interior Page becomes one PDF page (left-page then right-page for each
// interior Spread). Cover spreads (Spread.isCover == true) are skipped; they
// require separate spine-geometry handling.
// TODO: M6 cover/spine PDF — cover spread needs spine-width calculation from
// page count and paper type, and a different bleed geometry.
//
// ### Coordinate system — Y-FLIP CONVENTION
//
// CoreGraphics PDF contexts use a BOTTOM-LEFT origin (y increases upward).
// CanvasGeometry uses TOP-LEFT origin (y increases downward), matching SwiftUI.
//
// CHOSEN STRATEGY: At the start of each PDF page we install a single CTM flip:
//
//   context.translateBy(x: 0, y: pageHeightPts)
//   context.scaleBy(x: 1, y: -1)
//
// After this transform the context behaves like a top-left-origin system:
//   • (0, 0) maps to the top-left of the MediaBox
//   • y increases downward
//
// ALL subsequent drawing (backgrounds, images, text boxes) uses the post-flip
// top-left coordinate system. This means:
//   • Rects computed from CanvasGeometry.frame(for:in:) can be used directly.
//   • Text drawn via CTFrameDraw is subject to an additional per-text-frame flip
//     because CoreText also uses bottom-left; see drawText(…) for details.
//
// The page-box rects (MediaBox, TrimBox, BleedBox) are supplied in the
// ORIGINAL bottom-left PDF coordinate system — they are computed before the
// CTM flip is applied, using the helper pageBoxRect(…).
//
// ### PDF/X-3 notes
// The auxiliaryInfo dict from PDFXConformance.outputIntentAuxiliaryInfo(title:)
// is passed at context creation. TrimBox and BleedBox are set per-page via the
// page-info dictionary. See PDFXConformance.swift for conformance caveats.

// MARK: - PDFExportError

/// Errors thrown by `PDFExporter.export(…)` and `PDFExporter.exportCover(…)`.
enum PDFExportError: Error, LocalizedError, Equatable {
    case cannotCreateContext
    case noInteriorPages
    case noCoverSpread

    var errorDescription: String? {
        switch self {
        case .cannotCreateContext:
            return "Could not create PDF rendering context at the destination URL."
        case .noInteriorPages:
            return "The project contains no interior pages to export."
        case .noCoverSpread:
            return "The project contains no cover spread to export."
        }
    }
}

// MARK: - PDFExporter

/// Synchronous PDF/X-3 exporter. Call on a background thread for large books.
///
/// v1 exports only interior pages (cover skipped — see TODO M6 above).
enum PDFExporter {

    // MARK: - Public API

    /// Renders all interior pages of `document.project` to a PDF/X-3 file at `url`.
    ///
    /// - Parameters:
    ///   - document: The source document (provides project model + full-res image data).
    ///   - url:      Destination file URL. The file is overwritten if it exists.
    /// - Throws: `PDFExportError` or any error from the underlying Core Graphics APIs.
    /// - Parameter progress: optional callback invoked after each page is rendered
    ///   with `(completedPages, totalPages)`. Called on the calling thread (run the
    ///   export off the main thread and marshal UI updates back yourself).
    static func export(
        document: SmartFotoDocument,
        to url: URL,
        progress: ((_ completed: Int, _ total: Int) -> Void)? = nil
    ) throws {
        let project = document.project
        let spec    = project.spec

        // Collect interior spreads only (cover spread is index 0 by convention).
        let interiorSpreads = project.spreads.filter { !$0.isCover }
        guard !interiorSpreads.isEmpty else { throw PDFExportError.noInteriorPages }

        // Build flat list of pages: left then right for each interior spread.
        let pages: [Page] = interiorSpreads.flatMap { [$0.leftPage, $0.rightPage] }

        // Trim and bleed dimensions in points (72 pts per inch).
        let trimW   = spec.trimSize.width  * 72.0   // points
        let trimH   = spec.trimSize.height * 72.0   // points
        let bleedPt = spec.bleed          * 72.0    // points

        // MediaBox: trim + bleed on all four sides.
        let pageW = trimW + 2 * bleedPt
        let pageH = trimH + 2 * bleedPt

        // The MediaBox is defined in the raw PDF bottom-left coordinate system.
        // Its origin is always (0, 0) for each page.
        var mediaBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)

        // Build the sRGB color space for all drawing.
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        // Create the PDF context targeting the destination URL.
        // auxiliaryInfo carries the PDF/X-3 OutputIntent and document metadata.
        let auxInfo = PDFXConformance.outputIntentAuxiliaryInfo(title: project.title)
        // Bridge [String: Any] → NSDictionary → CFDictionary for the CGContext initializer.
        let auxCFDict = auxInfo as NSDictionary as CFDictionary
        guard let ctx = CGContext(url as CFURL,
                                  mediaBox: &mediaBox,
                                  auxCFDict) else {
            throw PDFExportError.cannotCreateContext
        }

        // Build an asset lookup map for quick access during page rendering.
        let assetMap: [UUID: Asset] = Dictionary(
            uniqueKeysWithValues: project.assets.map { ($0.id, $0) }
        )
        // Decode each image at most once across the whole export.
        let cache = ImageCache()

        // Free each decoded image after the last page that draws it. Keeping
        // every full-res bitmap until the end grew export memory by the decoded
        // size of every photo in the book (~96 MB per 24 MP photo).
        var lastPageUsing: [String: Int] = [:]
        for (i, page) in pages.enumerated() {
            for frame in page.frames {
                if let id = frame.assetID, let asset = assetMap[id] {
                    lastPageUsing[asset.relativePath] = i
                }
            }
        }

        // Render each page.
        for (i, page) in pages.enumerated() {
            try autoreleasepool {
                try drawPage(
                    page,
                    context: ctx,
                    document: document,
                    assetMap: assetMap,
                    cache: cache,
                    trimW: trimW,
                    trimH: trimH,
                    bleedPt: bleedPt,
                    pageW: pageW,
                    pageH: pageH,
                    colorSpace: srgb
                )
            }
            for (key, last) in lastPageUsing where last == i { cache.evict(key) }
            progress?(i + 1, pages.count)
        }

        ctx.closePDF()
    }

    // MARK: - Cover Export

    /// Renders the cover spread of `document.project` to a single-page PDF/X-3 file at `url`.
    ///
    /// The cover sheet is one wide page containing (left-to-right):
    ///   [back cover] [spine] [front cover]
    /// with outer bleed/wrap/flap as computed by `CoverGeometry`.
    ///
    /// ### Coordinate system
    /// Identical to `export(document:to:)`: a page-level CTM flip is installed so
    /// subsequent drawing uses top-left-origin coordinates. All rects from
    /// `CoverGeometry.CoverLayout` are already in top-left space and can be used
    /// directly for drawing.
    ///
    /// ### Page mapping
    ///   • `coverSpread.rightPage` → front-cover panel
    ///   • `coverSpread.leftPage`  → back-cover panel
    ///
    /// ### Simplifications (documented)
    ///   • For image-wrap covers, photo frames on the cover pages are rendered to
    ///     the trim panel rect only. Images do not automatically extend into the
    ///     wrap area. A full-bleed photo placed on the cover page will fill the trim
    ///     panel; if the designer wants the image to reach the wrap edge, the frame
    ///     should be set to full-bleed (0,0,1,1) in normalized space, and this code
    ///     will render it to the panel rect. Extending into the wrap zone would
    ///     require knowing which edges are "outer" per panel, which is a future
    ///     enhancement. TODO: extend full-bleed frames into the wrap area.
    ///   • Dust-jacket flap panels are left blank (white). Their design is typically
    ///     handled separately outside the cover spread.
    ///
    /// - Parameters:
    ///   - document: The source document (provides project model + full-res image data).
    ///   - url:      Destination file URL. The file is overwritten if it exists.
    /// - Throws: `PDFExportError` or any error from the underlying Core Graphics APIs.
    static func exportCover(document: SmartFotoDocument, to url: URL) throws {
        let project = document.project

        // Locate the cover spread.
        guard let coverSpread = project.spreads.first(where: { $0.isCover }) else {
            throw PDFExportError.noCoverSpread
        }

        // Build the cover layout geometry.
        let coverLayout = CoverGeometry.layout(for: project)

        // Build an sRGB color space for all drawing.
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        // Build PDF/X-3 auxiliary info (same as interior pages).
        let auxInfo = PDFXConformance.outputIntentAuxiliaryInfo(title: project.title)
        let auxCFDict = auxInfo as NSDictionary as CFDictionary

        // The MediaBox is in PDF bottom-left coordinates.
        var mediaBox = coverLayout.mediaBoxRect

        guard let ctx = CGContext(url as CFURL,
                                  mediaBox: &mediaBox,
                                  auxCFDict) else {
            throw PDFExportError.cannotCreateContext
        }

        // Build an asset lookup map.
        let assetMap: [UUID: Asset] = Dictionary(
            uniqueKeysWithValues: project.assets.map { ($0.id, $0) }
        )

        // --- Set up per-page PDF box dictionaries ---
        //
        // TrimBox in PDF bottom-left coords = coverLayout.trimBoxRectForPDF
        // BleedBox = MediaBox (full sheet)
        let sheetH      = coverLayout.sheetSize.height
        let trimBoxPDF  = coverLayout.trimBoxRectForPDF
        let mediaBoxPDF = coverLayout.mediaBoxRect

        let pageInfo: NSDictionary = [
            kCGPDFContextMediaBox: boxData(mediaBoxPDF),
            kCGPDFContextTrimBox:  boxData(trimBoxPDF),
            kCGPDFContextBleedBox: boxData(mediaBoxPDF)
        ]

        ctx.beginPDFPage(pageInfo as CFDictionary)

        // --- Install Y-flip CTM (identical to drawPage in interior export) ---
        //
        // After this transform, (0,0) = top-left of the MediaBox and y increases
        // downward, matching the top-left rects in CoverLayout.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: sheetH)
        ctx.scaleBy(x: 1, y: -1)

        let fullSheetRect = CGRect(x: 0, y: 0,
                                   width: coverLayout.sheetSize.width,
                                   height: coverLayout.sheetSize.height)

        // 1. Fill the entire sheet with white.
        let white = CGColor(colorSpace: srgb, components: [1, 1, 1, 1])
            ?? CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [1, 1, 1, 1])!
        ctx.setFillColor(white)
        ctx.fill(fullSheetRect)

        // 2. Fill panel backgrounds across the FULL sheet height (partitioned at
        //    the spine folds) so background colours reach the trimmed/wrapped
        //    edges with no white strips. `.none` backgrounds stay white.
        let sheetTLHeight = coverLayout.sheetSize.height
        let backRegion  = CGRect(x: 0, y: 0,
                                 width: coverLayout.backSpineFoldX, height: sheetTLHeight)
        let spineRegion = CGRect(x: coverLayout.backSpineFoldX, y: 0,
                                 width: coverLayout.frontSpineFoldX - coverLayout.backSpineFoldX,
                                 height: sheetTLHeight)
        let frontRegion = CGRect(x: coverLayout.frontSpineFoldX, y: 0,
                                 width: coverLayout.sheetSize.width - coverLayout.frontSpineFoldX,
                                 height: sheetTLHeight)
        drawBackground(coverSpread.leftPage.background,  in: backRegion,  context: ctx, colorSpace: srgb)
        drawBackground(coverSpread.rightPage.background, in: spineRegion, context: ctx, colorSpace: srgb)
        drawBackground(coverSpread.rightPage.background, in: frontRegion, context: ctx, colorSpace: srgb)

        // 3. Render cover panel content (photos + text) into the trim panels.
        //    Cover photos fill the trim panel only; extending them into the wrap
        //    is a future enhancement (see doc comment), so bleedExpansion is 0.
        let cache = ImageCache()
        drawCoverPanel(
            page: coverSpread.leftPage,
            panelRect: coverLayout.backPanelRect,
            document: document, assetMap: assetMap, cache: cache,
            context: ctx, colorSpace: srgb
        )
        drawCoverPanel(
            page: coverSpread.rightPage,
            panelRect: coverLayout.frontPanelRect,
            document: document, assetMap: assetMap, cache: cache,
            context: ctx, colorSpace: srgb
        )

        // 4. Render the spine title (its background is part of `spineRegion` above).
        drawSpinePanel(
            coverSpread: coverSpread,
            spineRect: coverLayout.spinePanelRect,
            project: project,
            context: ctx,
            colorSpace: srgb
        )

        ctx.restoreGState()
        ctx.endPDFPage()
        ctx.closePDF()
    }

    // MARK: - Cover Panel Rendering

    /// Draws a single cover panel (front or back) by projecting its page's
    /// normalized template rects into `panelRect`.
    ///
    /// This mirrors `drawPage(…)` exactly, but instead of a per-page MediaBox the
    /// drawing bounds are the cover panel rect within the wider cover sheet.
    ///
    /// The `panelRect` is in top-left coordinate space (post-CTM-flip), so
    /// `CanvasGeometry.frame(for:in:)` can be used directly.
    ///
    /// Backgrounds are filled by the caller across the full sheet (for bleed); this
    /// only draws the panel's photos and text, sharing `drawPageContent` with the
    /// interior renderer so the two can't drift.
    private static func drawCoverPanel(
        page: Page,
        panelRect: CGRect,
        document: SmartFotoDocument,
        assetMap: [UUID: Asset],
        cache: ImageCache,
        context ctx: CGContext,
        colorSpace: CGColorSpace
    ) {
        drawPageContent(
            page,
            contentBounds: panelRect,
            bleedExpansion: 0,
            document: document,
            assetMap: assetMap,
            cache: cache,
            context: ctx,
            colorSpace: colorSpace
        )
    }

    // MARK: - Spine Panel Rendering

    /// Draws the spine panel of the cover.
    ///
    /// The spine is filled with the cover spread's background color (if any), or
    /// with the front-cover page's background color, or white as a final fallback.
    ///
    /// A centered, rotated title string is drawn on the spine if the `spineRect`
    /// is wide enough to be legible (≥ 10 points wide).
    ///
    /// ### Rotation convention
    /// The book title is drawn rotated 90° CCW so it reads left-to-right when the
    /// book is placed flat with the spine facing up (Blurb convention). The rotation
    /// is applied as a local CTM transform within a saved graphics state.
    private static func drawSpinePanel(
        coverSpread: Spread,
        spineRect: CGRect,
        project: BookProject,
        context ctx: CGContext,
        colorSpace: CGColorSpace
    ) {
        // The spine background is filled by the caller across the full sheet
        // height (see `exportCover` step 2), so we only draw the title here.

        // Draw the title centered on the spine, rotated 90° CCW, if the spine is
        // wide enough to be legible (minimum practical width ≈ 10 pts ≈ 0.14").
        let minSpineForText: CGFloat = 10.0
        guard spineRect.width >= minSpineForText, !project.title.isEmpty else { return }

        // Choose a font size proportional to spine width, capped reasonably.
        // A spine that is 20 pts wide can fit about a 9–10 pt font when rotated.
        let fontSize = min(spineRect.width * 0.6, 14.0)
        let font: CTFont = CTFontCreateWithName("Helvetica Neue" as CFString, fontSize, nil)

        // Use white text if the spine background is dark (approximation: always
        // use black unless the background fill is explicitly dark). For simplicity
        // we use black text, which is legible on white/light spines.
        // TODO: compute contrast color based on background luminance.
        let textColor = CGColor(colorSpace: colorSpace, components: [0, 0, 0, 1])
            ?? CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [0, 0, 0, 1])!

        let attrs: NSMutableDictionary = [
            kCTFontAttributeName as NSString:            font,
            kCTForegroundColorAttributeName as NSString: textColor
        ]
        guard let attrStr = CFAttributedStringCreate(
            nil,
            project.title as CFString,
            attrs as CFDictionary
        ) else { return }

        let framesetter = CTFramesetterCreateWithAttributedString(attrStr)

        ctx.saveGState()

        // The spine is a vertical strip. We rotate the drawing context 90° CCW so
        // that text flows along the spine (readable when the book is laid flat,
        // spine up). The rotation pivot is the center of the spine rect.
        //
        // Steps (all in top-left space, which has already been flipped at the page level):
        //
        // 1. Translate to the center of the spine rect.
        // 2. Rotate -90° (which in a top-left system produces 90° CCW visual rotation,
        //    because the top-left CTM has y flipped relative to CoreGraphics native).
        //    Wait — we are already in the page-level flipped context (y increases down).
        //    In this top-left system, rotating by +π/2 (CCW in standard math coords,
        //    which maps to CW visually in a standard monitor view) causes the text
        //    to read bottom-up. Rotating by -π/2 makes the text read top-down along
        //    the spine — the Blurb convention (spine text reads from bottom to top
        //    when the book is upright). We use -π/2 (CW rotation in the top-left system).
        //
        // After rotation the text fits in a rect of size (spineHeight × spineWidth),
        // centered at the pivot.

        let spineCX = spineRect.midX
        let spineCY = spineRect.midY

        ctx.translateBy(x: spineCX, y: spineCY)
        // Rotate -90° (CW in top-left space → text reads from top to bottom
        // along the spine when the book is upright; standard Blurb orientation).
        ctx.rotate(by: -.pi / 2)

        // In the rotated sub-context, the available draw area is:
        //   width  = spineRect.height  (the spine's height becomes our text width)
        //   height = spineRect.width   (the spine's width becomes our text height)
        // Center the text rect in this rotated space.
        let textAreaWidth  = spineRect.height
        let textAreaHeight = spineRect.width
        let textRect = CGRect(
            x: -textAreaWidth  / 2.0,
            y: -textAreaHeight / 2.0,
            width:  textAreaWidth,
            height: textAreaHeight
        )

        // CoreText uses bottom-left coords. Apply the same local counter-flip as drawText(…).
        let flipY = textRect.minY + textRect.maxY
        ctx.translateBy(x: 0, y: flipY)
        ctx.scaleBy(x: 1, y: -1)

        let framePath = CGPath(rect: textRect, transform: nil)
        let ctFrame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: 0, length: 0),
            framePath,
            nil
        )
        CTFrameDraw(ctFrame, ctx)

        ctx.restoreGState()
    }

    // MARK: - Per-Page Rendering

    /// Draws a single `Page` as one PDF page in `context`.
    private static func drawPage(
        _ page: Page,
        context ctx: CGContext,
        document: SmartFotoDocument,
        assetMap: [UUID: Asset],
        cache: ImageCache,
        trimW: CGFloat,
        trimH: CGFloat,
        bleedPt: CGFloat,
        pageW: CGFloat,
        pageH: CGFloat,
        colorSpace: CGColorSpace
    ) throws {
        // --- Page-box rects in the raw bottom-left PDF coordinate system ---
        //
        // MediaBox: full page including bleed.
        let mediaBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)

        // TrimBox: inset from MediaBox by bleedPt on all sides.
        // In bottom-left coords: origin = (bleedPt, bleedPt).
        let trimBox = CGRect(x: bleedPt, y: bleedPt, width: trimW, height: trimH)

        // BleedBox: same as MediaBox (the bleed extends to the full page edge).
        let bleedBox = mediaBox

        // Pack box rects into CFData for the page-info dictionary.
        // CGPDFContext expects each box value to be a CFData wrapping the CGRect bytes.
        // Bridge via NSDictionary to satisfy the CFDictionary parameter.
        let pageInfo: NSDictionary = [
            kCGPDFContextMediaBox: boxData(mediaBox),
            kCGPDFContextTrimBox:  boxData(trimBox),
            kCGPDFContextBleedBox: boxData(bleedBox)
        ]

        ctx.beginPDFPage(pageInfo as CFDictionary)

        // --- Install Y-flip CTM so we can use top-left coordinates throughout ---
        //
        // After this transform:
        //   • (0, 0) = top-left corner of the MediaBox
        //   • x increases rightward, y increases DOWNWARD
        ctx.saveGState()
        ctx.translateBy(x: 0, y: pageH)
        ctx.scaleBy(x: 1, y: -1)

        // The page drawing bounds in top-left coordinates: the full MediaBox.
        // Origin is (0,0) = top-left; size = (pageW, pageH).
        let mediaRect = CGRect(x: 0, y: 0, width: pageW, height: pageH)

        // The trim rect inside the bleed area, in top-left coords.
        // After the flip, the bleed offset is still (bleedPt, bleedPt) from the
        // top-left corner because we translated the full height then inverted y.
        let trimRect = CGRect(x: bleedPt, y: bleedPt, width: trimW, height: trimH)

        // 1. Fill the entire MediaBox with white (default background).
        // CGColor(colorSpace:components:) returns Optional; fall back to DeviceRGB white.
        let white = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1])
            ?? CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [1, 1, 1, 1])!
        ctx.setFillColor(white)
        ctx.fill(mediaRect)

        // 2. Draw the page background fill over the FULL bleed (mediaRect), not
        //    just the trim — otherwise a coloured background leaves white strips
        //    in the bleed that show after Blurb trims the page.
        drawBackground(page.background, in: mediaRect, context: ctx, colorSpace: colorSpace)

        // 3. Draw photo frames + text. Full-bleed frames are expanded into the
        //    bleed (bleedPt) so edge-to-edge photos also reach the trimmed edge.
        drawPageContent(
            page,
            contentBounds: trimRect,
            bleedExpansion: bleedPt,
            document: document,
            assetMap: assetMap,
            cache: cache,
            context: ctx,
            colorSpace: colorSpace
        )

        ctx.restoreGState()
        ctx.endPDFPage()
    }

    // MARK: - Shared Page Content

    /// Draws a page's photo frames and text elements into `contentBounds`
    /// (top-left coordinate space). Shared by interior pages and cover panels so
    /// the two renderers can't drift. Background fills are the caller's job.
    ///
    /// - Parameter bleedExpansion: amount (points) to extend frames whose edges
    ///   touch the page boundary outward into the bleed, so full-bleed photos
    ///   reach the trimmed edge. Pass `0` to disable (e.g. cover panels, where
    ///   the wrap region is handled separately).
    private static func drawPageContent(
        _ page: Page,
        contentBounds: CGRect,
        bleedExpansion: CGFloat,
        document: SmartFotoDocument,
        assetMap: [UUID: Asset],
        cache: ImageCache,
        context ctx: CGContext,
        colorSpace: CGColorSpace
    ) {
        for frame in page.frames {
            guard
                let assetID = frame.assetID,
                let asset   = assetMap[assetID]
            else { continue }

            let normRect = page.normalizedSlotRect(frame.slotIndex, spacing: document.project.spacing)
                ?? CGRect(x: 0, y: 0, width: 1, height: 1)

            var frameRect = CanvasGeometry.frame(for: normRect, in: contentBounds)
            if bleedExpansion > 0 {
                frameRect = expandToBleed(frameRect, normRect: normRect, bleed: bleedExpansion)
            }

            guard let imageData = document.pendingAssetData[asset.relativePath] else { continue }

            drawImage(
                data: imageData,
                asset: asset,
                frame: frame,
                frameRect: frameRect,
                cache: cache,
                context: ctx,
                colorSpace: colorSpace
            )
        }

        for text in page.texts {
            let textRect = CanvasGeometry.frame(for: text.rect.cgRect, in: contentBounds)
            drawText(text, in: textRect, context: ctx, colorSpace: colorSpace)
        }
    }

    /// Extends a projected frame rect outward by `bleed` on any edge whose
    /// normalized rect touches the page boundary (0 or 1). Top-left coordinates.
    private static func expandToBleed(_ rect: CGRect, normRect: CGRect, bleed: CGFloat) -> CGRect {
        let eps: CGFloat = 1e-6
        var r = rect
        if normRect.minX <= eps        { r.origin.x -= bleed; r.size.width  += bleed }
        if normRect.maxX >= 1 - eps    { r.size.width  += bleed }
        if normRect.minY <= eps        { r.origin.y -= bleed; r.size.height += bleed }
        if normRect.maxY >= 1 - eps    { r.size.height += bleed }
        return r
    }

    // MARK: - Background

    private static func drawBackground(
        _ fill: BackgroundFill,
        in rect: CGRect,
        context ctx: CGContext,
        colorSpace: CGColorSpace
    ) {
        switch fill {
        case .none:
            break   // white already painted in step 1
        case .color(let hex):
            if let cgColor = cgColor(fromHex: hex, colorSpace: colorSpace) {
                ctx.setFillColor(cgColor)
                ctx.fill(rect)
            }
        }
    }

    // MARK: - Image Drawing

    /// Print resolution photos are embedded at. Print can't use more, and frames
    /// whose photo can't reach it keep every original pixel.
    static let targetExportDPI: Double = 300

    /// The long-edge pixel size to decode `asset` at so the crop visible in a
    /// frame of `frameSize` points reaches `targetExportDPI` — never larger than
    /// the original. Decoding full 24 MP photos for small frames multiplied
    /// export memory and PDF size for no print benefit.
    static func decodeLongEdge(asset: Asset, transform: PhotoTransform, frameSize: CGSize) -> Int {
        let full = max(asset.pixelWidth, asset.pixelHeight)
        let visible = CanvasGeometry.sourceRect(
            transform: transform,
            imagePixelSize: CGSize(width: asset.pixelWidth, height: asset.pixelHeight),
            frameSize: frameSize
        )
        guard full > 0, visible.width > 0 else { return full }
        // The crop has the frame's aspect ratio, so the width ratio holds for height too.
        let neededPixels = Double(frameSize.width) / 72.0 * targetExportDPI
        let ratio = min(1.0, neededPixels / Double(visible.width))
        return max(1, Int((Double(full) * ratio).rounded(.up)))
    }

    /// Draws a placed photo into `frameRect`, applying the crop from
    /// `CanvasGeometry.sourceRect(transform:imagePixelSize:frameSize:)`.
    ///
    /// Steps:
    /// 1. Decode a `CGImage` from `data` at the frame's print resolution
    ///    (`decodeLongEdge`), correcting EXIF orientation.
    /// 2. Compute the source rect (visible crop) in image pixel space.
    /// 3. Clip the context to `frameRect`.
    /// 4. Crop the image to the source rect.
    /// 5. Draw the cropped image scaled to fill `frameRect`.
    private static func drawImage(
        data: Data,
        asset: Asset,
        frame: PhotoFrame,
        frameRect: CGRect,
        cache: ImageCache,
        context ctx: CGContext,
        colorSpace: CGColorSpace
    ) {
        guard frameRect.width > 0, frameRect.height > 0 else { return }

        // Decode once per asset and size (cached), at the resolution this frame
        // needs for print, with EXIF orientation applied by ImageIO.
        guard let image = cache.orientedImage(
            forKey: asset.relativePath,
            data: data,
            maxPixelSize: decodeLongEdge(asset: asset, transform: frame.transform,
                                         frameSize: frameRect.size)
        ) else { return }

        let pixelSize = CGSize(
            width:  CGFloat(image.width),
            height: CGFloat(image.height)
        )
        let frameSize = CGSize(width: frameRect.width, height: frameRect.height)

        // --- Compute source rect (image-pixel crop window) ---
        //
        // CanvasGeometry.sourceRect(transform:imagePixelSize:frameSize:) returns a
        // CGRect in IMAGE PIXEL coordinates describing which portion of the image
        // is visible through the frame. The rect may extend outside [0,imageSize]
        // if the image doesn't fully cover the frame; we clamp it below.
        var srcRect = CanvasGeometry.sourceRect(
            transform: frame.transform,
            imagePixelSize: pixelSize,
            frameSize: frameSize
        )

        // Clamp source rect to valid image bounds.
        let validBounds = CGRect(origin: .zero, size: pixelSize)
        srcRect = srcRect.intersection(validBounds)
        guard srcRect.width > 0, srcRect.height > 0 else { return }

        // Crop the CGImage to the source rect.
        guard let cropped = image.cropping(to: srcRect) else { return }

        // --- Draw the cropped image into frameRect ---
        //
        // We are in a flipped (top-left) context. CGContext.draw(_:in:) maps the
        // image's bottom-left to the rect's origin in the current coordinate system.
        // Since our CTM is already flipped (top-left), we need to un-flip the image
        // for a single draw call, OR draw with a per-image flip.
        //
        // Strategy: save state → translate to bottom of frameRect → scale(1,-1) →
        // draw the image in a rect whose origin is now at the flipped top-left.
        // This is equivalent to drawing the image right-side-up in the flipped context.
        ctx.saveGState()

        // Clip to frame rect.
        ctx.clip(to: frameRect)

        // Convert frameRect to un-flipped coordinates for the actual draw call.
        // In the flipped coordinate system (top-left), drawing an image with
        // CGContext.draw produces a vertically-mirrored result because CGContext's
        // draw always expects bottom-left-origin rect semantics.
        // Fix: apply a local flip around the frame's vertical center.
        let flipY = frameRect.minY + frameRect.maxY   // = 2 * midY
        ctx.translateBy(x: 0, y: flipY)
        ctx.scaleBy(x: 1, y: -1)

        // In the un-flipped sub-context, draw the cropped image to fill the frame.
        ctx.draw(cropped, in: frameRect)

        ctx.restoreGState()
    }

    // MARK: - Text Drawing

    /// Draws a `TextElement` into `textRect` using CoreText.
    ///
    /// CoreText also uses a bottom-left coordinate system for CTFrameDraw.
    /// The drawing context is currently in flipped (top-left) mode from the
    /// page-level CTM. We apply another local flip — identical to the one in
    /// drawImage — so that CoreText text renders right-side-up.
    private static func drawText(
        _ text: TextElement,
        in textRect: CGRect,
        context ctx: CGContext,
        colorSpace: CGColorSpace
    ) {
        guard !text.string.isEmpty, textRect.width > 0, textRect.height > 0 else { return }

        ctx.saveGState()

        // Build NSFont for the given font name and size.
        // The fontSize stored on TextElement is in "points at 1×" — for PDF export
        // this is already in PDF points which matches our coordinate system.
        let fontSize = CGFloat(text.fontSize)
        // CTFontCreateWithName always succeeds (falls back to a system font if the
        // name isn't found), so we use it directly without Optional binding.
        let font: CTFont = CTFontCreateWithName(text.fontName as CFString, fontSize, nil)

        // Resolve color. Fall back to opaque black in the given color space.
        let textColor = cgColor(fromHex: text.colorHex, colorSpace: colorSpace)
            ?? CGColor(colorSpace: colorSpace, components: [0, 0, 0, 1])
            ?? CGColor(colorSpace: CGColorSpaceCreateDeviceGray(), components: [0, 1])
            ?? {
                // Last-resort: create a black CGColor via the generic DeviceRGB path.
                let devRGB = CGColorSpaceCreateDeviceRGB()
                return CGColor(colorSpace: devRGB, components: [0, 0, 0, 1])!
            }()

        // CoreText paragraph style for alignment.
        var ctAlignment = ctTextAlignment(text.alignment)
        let paragraphStyle = withUnsafeBytes(of: &ctAlignment) { buf -> CTParagraphStyle in
            let setting = CTParagraphStyleSetting(
                spec: .alignment,
                valueSize: MemoryLayout<CTTextAlignment>.size,
                value: buf.baseAddress!
            )
            return CTParagraphStyleCreate([setting], 1)
        }

        // Build attributed string.
        // Use NSMutableDictionary to avoid Swift-bridging issues with CFString keys.
        let attrs: NSMutableDictionary = [
            kCTFontAttributeName            as NSString: font,
            kCTForegroundColorAttributeName as NSString: textColor,
            kCTParagraphStyleAttributeName  as NSString: paragraphStyle
        ]
        let attrStr = CFAttributedStringCreate(
            nil,
            text.string as CFString,
            attrs as CFDictionary
        )!

        // Build framesetter and frame.
        let framesetter = CTFramesetterCreateWithAttributedString(attrStr)

        // The CTFrame path must be in CoreText's bottom-left coordinate system.
        // We will apply a local flip so that the text rect in our top-left system
        // maps correctly.
        //
        // Local flip around textRect's center (same approach as image drawing):
        let flipY = textRect.minY + textRect.maxY
        ctx.translateBy(x: 0, y: flipY)
        ctx.scaleBy(x: 1, y: -1)

        // After the local flip, textRect.minY and maxY are swapped in raw coords.
        // In the locally un-flipped coordinate space, the rect occupies the same
        // region, so we can pass textRect directly to CTFramesetterCreateFrame.
        let framePath = CGPath(rect: textRect, transform: nil)
        let ctFrame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: 0, length: 0),
            framePath,
            nil
        )

        CTFrameDraw(ctFrame, ctx)

        ctx.restoreGState()
    }

    // MARK: - Helpers

    /// Packs a `CGRect` into a `CFData` suitable for use as a PDF box value in
    /// the per-page info dictionary.
    ///
    /// The CoreGraphics PDF page-info dictionary expects each box
    /// (kCGPDFContextMediaBox, kCGPDFContextTrimBox, kCGPDFContextBleedBox) to
    /// be provided as a `CFData` object whose raw bytes contain the `CGRect`.
    /// This matches the documented format used by `CGPDFContextBeginPage`.
    static func boxData(_ rect: CGRect) -> CFData {
        var r = rect
        return Data(bytes: &r, count: MemoryLayout<CGRect>.size) as CFData
    }

    /// Converts a CSS-style hex color string (e.g. `"#FF0000"` or `"FF0000"`)
    /// to a `CGColor` in the given color space.
    static func cgColor(fromHex hex: String, colorSpace: CGColorSpace) -> CGColor? {
        guard let c = HexColor.rgb(from: hex) else { return nil }
        return CGColor(colorSpace: colorSpace, components: [CGFloat(c.r), CGFloat(c.g), CGFloat(c.b), 1.0])
    }

    /// Maps `TextAlignmentValue` to `CTTextAlignment`.
    private static func ctTextAlignment(_ alignment: TextAlignmentValue) -> CTTextAlignment {
        switch alignment {
        case .leading:  return .left
        case .center:   return .center
        case .trailing: return .right
        }
    }
}

// MARK: - ImageCache

/// Per-export decode cache: each asset is decoded at most once per size (an
/// asset reused across many pages was previously re-decoded every draw). EXIF
/// orientation is applied by ImageIO via the thumbnail-with-transform path,
/// which is correct for all eight orientations — including the mirrored ones
/// that a hand-rolled affine transform got wrong.
final class ImageCache {
    /// Decoded images by asset key, then by long-edge pixel size.
    private var images: [String: [Int: CGImage]] = [:]

    /// Returns the orientation-corrected image for `key` with a long edge of
    /// `maxPixelSize`, decoding and caching it on first request.
    ///
    /// - Parameter maxPixelSize: the long edge to decode at (the image's largest
    ///   dimension for full resolution). `0` (unknown) falls back to a plain
    ///   full-size decode without orientation correction.
    func orientedImage(forKey key: String, data: Data, maxPixelSize: Int) -> CGImage? {
        if let cached = images[key]?[maxPixelSize] { return cached }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }

        let image: CGImage?
        if maxPixelSize > 0 {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                 ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
        } else {
            image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        }

        if let image { images[key, default: [:]][maxPixelSize] = image }
        return image
    }

    /// Drops every decoded size of an image once no later page needs it.
    func evict(_ key: String) {
        images[key] = nil
    }
}
