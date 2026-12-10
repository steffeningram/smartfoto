import CoreGraphics
import CoreText
import Foundation
import ImageIO

// Drawing shared by interior pages and cover panels: frames, backgrounds,
// images (cropped via `CanvasGeometry.sourceRect`) and text.
extension PDFExporter {

    // MARK: - Shared Page Content

    /// Draws a page's photo frames and text elements into `contentBounds`
    /// (top-left coordinate space). Shared by interior pages and cover panels so
    /// the two renderers can't drift. Background fills are the caller's job.
    ///
    /// - Parameter bleedExpansion: amount (points) to extend frames whose edges
    ///   touch the page boundary outward into the bleed, so full-bleed photos
    ///   reach the trimmed edge. Pass `0` to disable (e.g. cover panels, where
    ///   the wrap region is handled separately).
    static func drawPageContent(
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
    static func expandToBleed(_ rect: CGRect, normRect: CGRect, bleed: CGFloat) -> CGRect {
        let eps: CGFloat = 1e-6
        var r = rect
        if normRect.minX <= eps        { r.origin.x -= bleed; r.size.width  += bleed }
        if normRect.maxX >= 1 - eps    { r.size.width  += bleed }
        if normRect.minY <= eps        { r.origin.y -= bleed; r.size.height += bleed }
        if normRect.maxY >= 1 - eps    { r.size.height += bleed }
        return r
    }

    // MARK: - Background

    static func drawBackground(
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
    static func drawImage(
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
    static func drawText(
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
    static func ctTextAlignment(_ alignment: TextAlignmentValue) -> CTTextAlignment {
        switch alignment {
        case .leading:  return .left
        case .center:   return .center
        case .trailing: return .right
        }
    }
}
