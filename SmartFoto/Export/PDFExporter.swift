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

/// Errors thrown by `PDFExporter.export(…)`.
enum PDFExportError: Error, LocalizedError, Equatable {
    case cannotCreateContext
    case noInteriorPages

    var errorDescription: String? {
        switch self {
        case .cannotCreateContext:
            return "Could not create PDF rendering context at the destination URL."
        case .noInteriorPages:
            return "The project contains no interior pages to export."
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
    static func export(document: SmartFotoDocument, to url: URL) throws {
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

        // Render each page.
        for page in pages {
            try drawPage(
                page,
                context: ctx,
                document: document,
                assetMap: assetMap,
                trimW: trimW,
                trimH: trimH,
                bleedPt: bleedPt,
                pageW: pageW,
                pageH: pageH,
                colorSpace: srgb
            )
        }

        ctx.closePDF()
    }

    // MARK: - Per-Page Rendering

    /// Draws a single `Page` as one PDF page in `context`.
    private static func drawPage(
        _ page: Page,
        context ctx: CGContext,
        document: SmartFotoDocument,
        assetMap: [UUID: Asset],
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

        // 2. Draw page background fill over the trim area (or full bleed for color fills).
        drawBackground(page.background, in: trimRect, context: ctx, colorSpace: colorSpace)

        // 3. Look up the layout template to get normalized frame rects.
        let template = LayoutTemplate.template(for: page.templateID)

        // 4. Draw photo frames.
        for frame in page.frames {
            guard
                let assetID = frame.assetID,
                let asset   = assetMap[assetID]
            else { continue }

            // Resolve the normalized rect for this slot from the template.
            let normRect: CGRect
            if let t = template, frame.slotIndex < t.frameRects.count {
                normRect = t.frameRects[frame.slotIndex].cgRect
            } else {
                // Fallback: full-bleed frame.
                normRect = CGRect(x: 0, y: 0, width: 1, height: 1)
            }

            // Project the normalized rect into the trim rect (top-left coords).
            // CanvasGeometry.frame(for:in:) uses top-left convention — matches here.
            let frameRect = CanvasGeometry.frame(for: normRect, in: trimRect)

            // Load full-resolution image data.
            guard let imageData = document.pendingAssetData[asset.relativePath] else {
                continue
            }

            drawImage(
                data: imageData,
                asset: asset,
                frame: frame,
                frameRect: frameRect,
                context: ctx,
                colorSpace: colorSpace
            )
        }

        // 5. Draw text elements.
        for text in page.texts {
            let normRect  = text.rect.cgRect
            let textRect  = CanvasGeometry.frame(for: normRect, in: trimRect)
            drawText(text, in: textRect, context: ctx, colorSpace: colorSpace)
        }

        ctx.restoreGState()
        ctx.endPDFPage()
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

    /// Draws a placed photo into `frameRect`, applying the crop from
    /// `CanvasGeometry.sourceRect(transform:imagePixelSize:frameSize:)`.
    ///
    /// Steps:
    /// 1. Decode full-res `CGImage` from `data`, correcting EXIF orientation.
    /// 2. Compute the source rect (visible crop) in image pixel space.
    /// 3. Clip the context to `frameRect`.
    /// 4. Crop the image to the source rect.
    /// 5. Draw the cropped image scaled to fill `frameRect`.
    private static func drawImage(
        data: Data,
        asset: Asset,
        frame: PhotoFrame,
        frameRect: CGRect,
        context ctx: CGContext,
        colorSpace: CGColorSpace
    ) {
        guard frameRect.width > 0, frameRect.height > 0 else { return }

        // --- Decode CGImage ---
        guard
            let src = CGImageSourceCreateWithData(data as CFData, nil),
            let rawImage = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return }

        // Correct EXIF orientation.
        let image = orientedImage(rawImage, source: src) ?? rawImage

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
        let alignment = ctTextAlignment(text.alignment)
        var ctAlignment = alignment
        let setting = CTParagraphStyleSetting(
            spec: .alignment,
            valueSize: MemoryLayout<CTTextAlignment>.size,
            value: &ctAlignment
        )
        let paragraphStyle = CTParagraphStyleCreate([setting], 1)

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
        let framesetter = CTFramesetterCreate(attrStr)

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
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let value = UInt32(h, radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >>  8) & 0xFF) / 255.0
        let b = CGFloat( value        & 0xFF) / 255.0
        return CGColor(colorSpace: colorSpace, components: [r, g, b, 1.0])
    }

    /// Returns the EXIF orientation value for a given image source.
    private static func exifOrientation(from source: CGImageSource) -> CGImagePropertyOrientation {
        guard
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let raw   = props[kCGImagePropertyOrientation] as? UInt32,
            let orient = CGImagePropertyOrientation(rawValue: raw)
        else {
            return .up
        }
        return orient
    }

    /// Returns a correctly-oriented `CGImage` by applying a transform for
    /// the EXIF orientation tag in the image source.
    ///
    /// CoreGraphics does not automatically apply EXIF orientation when decoding
    /// full-resolution images via `CGImageSourceCreateImageAtIndex`. We read the
    /// orientation tag and rotate/flip the image manually using a bitmap context.
    private static func orientedImage(
        _ image: CGImage,
        source: CGImageSource
    ) -> CGImage? {
        let orient = exifOrientation(from: source)
        guard orient != .up else { return image }   // nothing to do

        let w = image.width
        let h = image.height

        // Determine output dimensions after rotation.
        let rotated90or270 = (orient == .left || orient == .leftMirrored ||
                              orient == .right || orient == .rightMirrored)
        let outW = rotated90or270 ? h : w
        let outH = rotated90or270 ? w : h

        guard
            let cs  = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
            let ctx = CGContext(
                data:             nil,
                width:            outW,
                height:           outH,
                bitsPerComponent: 8,
                bytesPerRow:      0,
                space:            cs,
                bitmapInfo:       CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else { return nil }

        ctx.setAllowsAntialiasing(false)

        // Build the correction transform for each EXIF orientation case.
        //
        // The context output is (outW × outH). We transform so that when we draw
        // the raw image into CGRect(0,0,w,h), the visible result is correctly oriented.
        // All transforms assume a CoreGraphics bottom-left-origin context.
        //
        // Reference: EXIF 2.3 spec, Table 1; Apple TN2162.
        switch orient {
        case .up:
            break   // no-op, handled by the early return above

        case .upMirrored:
            // Flip horizontally: mirror along the vertical center line.
            ctx.translateBy(x: CGFloat(outW), y: 0)
            ctx.scaleBy(x: -1, y: 1)

        case .down:
            // Rotate 180°.
            ctx.translateBy(x: CGFloat(outW), y: CGFloat(outH))
            ctx.scaleBy(x: -1, y: -1)

        case .downMirrored:
            // Flip vertically: mirror along the horizontal center line.
            ctx.translateBy(x: 0, y: CGFloat(outH))
            ctx.scaleBy(x: 1, y: -1)

        case .left:
            // Rotate 90° CCW (outW = h, outH = w).
            ctx.translateBy(x: 0, y: CGFloat(outH))
            ctx.rotate(by: -CGFloat.pi / 2)

        case .leftMirrored:
            // Rotate 90° CCW + horizontal mirror.
            ctx.translateBy(x: CGFloat(outW), y: CGFloat(outH))
            ctx.rotate(by: -CGFloat.pi / 2)
            ctx.scaleBy(x: -1, y: 1)

        case .right:
            // Rotate 90° CW (outW = h, outH = w).
            ctx.translateBy(x: CGFloat(outW), y: 0)
            ctx.rotate(by: CGFloat.pi / 2)

        case .rightMirrored:
            // Rotate 90° CW + horizontal mirror.
            ctx.translateBy(x: 0, y: 0)
            ctx.rotate(by: CGFloat.pi / 2)
            ctx.scaleBy(x: 1, y: -1)
            ctx.translateBy(x: 0, y: -CGFloat(outW))

        @unknown default:
            break
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h)))
        return ctx.makeImage()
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
