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
// interior Spread). The cover spread (Spread.isCover == true) is not part of
// this file: `exportCover` renders it to its own PDF using `CoverGeometry`
// (back + spine + front, with wrap/flaps), as Blurb expects two uploads.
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
/// `export` writes the interior pages; `exportCover` writes the cover.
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

    // MARK: - Per-Page Rendering

    /// Draws a single `Page` as one PDF page in `context`.
    static func drawPage(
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
}
