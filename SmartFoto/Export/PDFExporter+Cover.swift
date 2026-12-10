import CoreGraphics
import CoreText
import Foundation
import ImageIO

// Cover PDF: back + spine + front panels laid out by `CoverGeometry`.
extension PDFExporter {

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
    static func drawCoverPanel(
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
    static func drawSpinePanel(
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
}
