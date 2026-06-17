import CoreGraphics
import Foundation

// MARK: - CanvasGeometry

/// Pure, UI-framework-agnostic geometry helpers for SmartFoto's spread canvas.
///
/// All functions are static so they can be called both from SwiftUI views (M4)
/// and from the PDF exporter (M5) without any shared state.
///
/// Coordinate systems used here:
/// - **Normalised page space** – [0, 1] × [0, 1], where (0,0) is top-left of
///   the page's trim area. This is the coordinate system stored in
///   `LayoutTemplate.frameRects` and `TextElement.rect`.
/// - **Page drawing bounds** – a `CGRect` in the display/render coordinate system
///   representing the pixel/point region the page occupies. The origin is the
///   top-left of the page's drawable area (usually after bleed/gutter offset).
/// - **Frame rect** – a `CGRect` in display coordinates derived by projecting a
///   normalised rect onto the page drawing bounds.
///
/// ### Coordinate-System Convention (SwiftUI vs. CoreGraphics)
/// SwiftUI and CoreGraphics both use top-left origins on macOS when working with
/// `CGRect` layout (SwiftUI geometry coordinates). The helpers below assume
/// **top-left origin** (y increases downward), which matches both SwiftUI's
/// GeometryReader output and CG contexts with a flipped transform (PDF). If you
/// need bottom-left origin (raw CoreGraphics PDF context), flip Y yourself before
/// calling `frame(for:in:)` — or pass a flipped `pageDrawingBounds`.
enum CanvasGeometry {

    // MARK: - Normalised → Display Coordinates

    /// Projects a normalised frame rectangle from template space onto the actual
    /// display/render rectangle for a page.
    ///
    /// - Parameters:
    ///   - normalised:       A `CGRect` in [0,1]×[0,1] page coordinates as stored
    ///                       in `LayoutTemplate.frameRects` (via `CodableCGRect.cgRect`).
    ///   - pageDrawingBounds: The pixel/point rect the page occupies in the canvas
    ///                       or render target. Origin is top-left.
    /// - Returns: The frame rectangle in the same coordinate system as
    ///            `pageDrawingBounds`.
    static func frame(for normalised: CGRect, in pageDrawingBounds: CGRect) -> CGRect {
        CGRect(
            x: pageDrawingBounds.minX + normalised.minX * pageDrawingBounds.width,
            y: pageDrawingBounds.minY + normalised.minY * pageDrawingBounds.height,
            width:  normalised.width  * pageDrawingBounds.width,
            height: normalised.height * pageDrawingBounds.height
        )
    }

    // MARK: - Aspect-Fill Default Transform

    /// Computes the default `PhotoTransform` that aspect-FILL fits an image into a
    /// frame, scaling the image so that it fully covers the frame with no empty
    /// border (the image is centre-cropped; excess is clipped).
    ///
    /// "Aspect-fill" means the smaller of the two scale factors (width-fit vs.
    /// height-fit) is discarded; the larger one is used so the image overflows the
    /// shorter dimension rather than leaving a letterbox gap.
    ///
    /// - Parameters:
    ///   - imagePixelSize: The native pixel size of the source image
    ///                     (`CGSize(width: asset.pixelWidth, height: asset.pixelHeight)`).
    ///   - frameSize:      The size of the display frame in any consistent unit
    ///                     (points, pixels, inches — must match for both args).
    /// - Returns: A `PhotoTransform` with `scale` set to the aspect-fill factor
    ///            and zero offset / rotation (i.e. centred crop).
    static func defaultAspectFillTransform(
        imagePixelSize: CGSize,
        frameSize: CGSize
    ) -> PhotoTransform {
        // `scale` is a RELATIVE zoom multiplier where 1.0 == aspect-fill, so a
        // freshly placed photo is just the identity transform (centred, filled).
        // This is resolution-independent: the same transform produces the same
        // crop whether rendered in the canvas (display points) or the PDF export
        // (PDF points), because the absolute fill factor is recomputed per
        // render context from the frame's aspect ratio in `sourceRect`.
        _ = (imagePixelSize, frameSize)   // retained for call-site/API stability
        return .identity
    }

    // MARK: - Aspect-Fill Window

    /// The aspect-fill crop window in image-pixel space at `scale == 1.0`: the
    /// largest centred sub-rect of the image whose aspect ratio matches the frame,
    /// so the image exactly covers the frame with no empty margins.
    ///
    /// This depends only on the frame's *aspect ratio*, never its absolute size,
    /// which is what makes the transform resolution-independent.
    private static func fillWindowSize(imagePixelSize: CGSize, frameAspect: CGFloat) -> CGSize {
        let imgAspect = imagePixelSize.width / imagePixelSize.height
        if imgAspect > frameAspect {
            // Image is proportionally wider than the frame → full height, cropped width.
            let h = imagePixelSize.height
            return CGSize(width: h * frameAspect, height: h)
        } else {
            // Image is proportionally taller/narrower → full width, cropped height.
            let w = imagePixelSize.width
            return CGSize(width: w, height: w / frameAspect)
        }
    }

    // MARK: - Applying a PhotoTransform

    /// Returns the source rectangle of the image that is visible through the frame,
    /// given the current `PhotoTransform`.
    ///
    /// The model stores `PhotoTransform.offsetX/Y` as fractions of the half crop
    /// window in [-1, 1], and `scale` as a RELATIVE zoom multiplier where 1.0 ==
    /// aspect-fill. The source rect is in **image pixel** coordinates.
    ///
    /// `frameSize` is used only for its *aspect ratio*, so the same transform
    /// produces the same crop at any output resolution (canvas points or PDF
    /// points) — this is what keeps the preview and the export consistent.
    ///
    /// Algorithm:
    /// 1. Compute the aspect-fill window in image-pixel space (scale 1.0).
    /// 2. Divide by `scale` to zoom in (scale ≥ 1.0 means a tighter crop).
    /// 3. Origin: image centre – half window – offset * halfWindow. A positive
    ///    offset pans the *image* in the same direction as the drag (the crop
    ///    window moves the opposite way), so the image follows the finger.
    ///
    /// - Returns: The sub-rect of the image (in pixel coordinates) rendered into
    ///   the frame. May extend outside [0, imageSize] if `scale < 1.0`; callers
    ///   clamp via `clampedZoomTransform`.
    static func sourceRect(
        transform: PhotoTransform,
        imagePixelSize: CGSize,
        frameSize: CGSize
    ) -> CGRect {
        guard transform.scale > 0,
              imagePixelSize.width > 0, imagePixelSize.height > 0,
              frameSize.width > 0, frameSize.height > 0 else {
            return CGRect(origin: .zero, size: imagePixelSize)
        }

        let frameAspect = frameSize.width / frameSize.height
        let fill = fillWindowSize(imagePixelSize: imagePixelSize, frameAspect: frameAspect)

        // Zoom in by `scale` (1.0 = aspect-fill).
        let visibleW = fill.width  / transform.scale
        let visibleH = fill.height / transform.scale

        // Centre of the image in pixel coordinates
        let imgCX = imagePixelSize.width  / 2.0
        let imgCY = imagePixelSize.height / 2.0

        // Offset in pixel space: offsetX is fraction of half visible window.
        let pixelOffsetX = transform.offsetX * (visibleW / 2.0)
        let pixelOffsetY = transform.offsetY * (visibleH / 2.0)

        let originX = imgCX - visibleW / 2.0 - pixelOffsetX
        let originY = imgCY - visibleH / 2.0 - pixelOffsetY

        return CGRect(x: originX, y: originY, width: visibleW, height: visibleH)
    }

    // MARK: - Clamping to Keep Coverage

    /// Clamps a `PhotoTransform` so the image always covers the frame completely
    /// (no empty margins visible).
    ///
    /// This is the "pan clamp" step: after the user drags or zooms, call this
    /// to prevent the image from sliding off-frame.
    ///
    /// - Parameters:
    ///   - transform:      The candidate (possibly out-of-bounds) transform.
    ///   - imagePixelSize: Native pixel dimensions of the source image.
    ///   - frameSize:      Display size of the frame (points).
    /// - Returns: A new `PhotoTransform` whose offsets are clamped so the source
    ///            rect falls entirely within the image.
    static func clampedTransform(
        _ transform: PhotoTransform,
        imagePixelSize: CGSize,
        frameSize: CGSize
    ) -> PhotoTransform {
        guard transform.scale > 0,
              imagePixelSize.width > 0, imagePixelSize.height > 0,
              frameSize.width > 0, frameSize.height > 0 else {
            return transform
        }

        // Visible window size in image-pixel space at current scale (relative model:
        // aspect-fill window divided by the zoom factor).
        let frameAspect = frameSize.width / frameSize.height
        let fill = fillWindowSize(imagePixelSize: imagePixelSize, frameAspect: frameAspect)
        let visibleW = fill.width  / transform.scale
        let visibleH = fill.height / transform.scale

        // Maximum pixel offset from centre that still keeps coverage
        // (half-image − half-window) in pixel space, then convert back to fraction
        let maxPixelOffsetX = max(0, (imagePixelSize.width  - visibleW) / 2.0)
        let maxPixelOffsetY = max(0, (imagePixelSize.height - visibleH) / 2.0)

        // Convert pixel offsets to normalised fraction of half-visible-window
        let halfW = visibleW / 2.0
        let halfH = visibleH / 2.0

        let maxNormX = halfW > 0 ? maxPixelOffsetX / halfW : 0
        let maxNormY = halfH > 0 ? maxPixelOffsetY / halfH : 0

        let clampedOffsetX = transform.offsetX.clamped(to: -maxNormX ... maxNormX)
        let clampedOffsetY = transform.offsetY.clamped(to: -maxNormY ... maxNormY)

        return PhotoTransform(
            scale: transform.scale,
            offsetX: clampedOffsetX,
            offsetY: clampedOffsetY,
            rotation: transform.rotation
        )
    }

    /// Ensures that `scale` is at least as large as the aspect-fill minimum, then
    /// clamps offsets.  Call this after a magnification gesture changes `scale`.
    ///
    /// - Parameters:
    ///   - transform:      The candidate transform after a zoom gesture.
    ///   - imagePixelSize: Native pixel dimensions.
    ///   - frameSize:      Display size of the frame (points).
    /// - Returns: A valid transform that covers the frame and keeps the image in-bounds.
    static func clampedZoomTransform(
        _ transform: PhotoTransform,
        imagePixelSize: CGSize,
        frameSize: CGSize
    ) -> PhotoTransform {
        let minScale = defaultAspectFillTransform(
            imagePixelSize: imagePixelSize,
            frameSize: frameSize
        ).scale

        var t = transform
        t.scale = max(transform.scale, minScale)
        return clampedTransform(t, imagePixelSize: imagePixelSize, frameSize: frameSize)
    }

    // MARK: - Guide Rects (Bleed / Safe-Margin)

    /// Returns the bleed-line rect and safe-margin rect for a page in display coordinates.
    ///
    /// The **bleed rect** expands outside the trim rect (negative inset).
    /// The **safe-margin rect** shrinks inside it (positive inset).
    ///
    /// - Parameters:
    ///   - pageDrawingBounds: The display rect of the trim area of the page.
    ///   - bleedPoints:       Bleed amount in display points (convert from inches
    ///                        using your render scale).
    ///   - safeMarginPoints:  Safe-margin inset in display points.
    /// - Returns: `(bleedRect, safeRect)` both in the same coordinate system as
    ///            `pageDrawingBounds`.
    static func guideRects(
        pageDrawingBounds: CGRect,
        bleedPoints: CGFloat,
        safeMarginPoints: CGFloat
    ) -> (bleedRect: CGRect, safeRect: CGRect) {
        let bleedRect = pageDrawingBounds.insetBy(dx: -bleedPoints, dy: -bleedPoints)
        let safeRect  = pageDrawingBounds.insetBy(dx: safeMarginPoints, dy: safeMarginPoints)
        return (bleedRect, safeRect)
    }

    // MARK: - Display-to-Offset Conversion Helpers

    /// Converts a drag translation (in display points) to a `PhotoTransform` offset
    /// delta in the normalised [-1, 1] space.
    ///
    /// Use this inside a `DragGesture.onChanged` handler to accumulate offsets.
    ///
    /// - Parameters:
    ///   - dragTranslation: The `.translation` from `DragGesture.Value`.
    ///   - transform:       The current transform (needed for visible window size).
    ///   - frameSize:       Display size of the frame.
    /// - Returns: `(deltaOffsetX, deltaOffsetY)` in normalised units.
    static func dragDeltaToNormalisedOffset(
        dragTranslation: CGSize,
        transform: PhotoTransform,
        frameSize: CGSize
    ) -> (dx: Double, dy: Double) {
        guard frameSize.width > 0, frameSize.height > 0 else {
            return (0, 0)
        }
        // A drag of `d` display points should translate the image by `d` points
        // (1:1, image follows the finger). An offset of `o` shifts the image by
        // `o * frameW/2` points (see `sourceRect`), so `o = 2 * d / frameW`. This
        // is independent of `scale` and image size, keeping panning consistent at
        // any zoom and resolution. The positive sign pairs with `sourceRect`'s
        // `- offset` term so dragging right moves the image right.
        let normDX = 2.0 * Double(dragTranslation.width)  / Double(frameSize.width)
        let normDY = 2.0 * Double(dragTranslation.height) / Double(frameSize.height)
        return (normDX, normDY)
    }
}

// MARK: - Comparable + clamped

private extension Comparable {
    /// Returns `self` clamped to `limits`.
    func clamped(to limits: ClosedRange<Self>) -> Self {
        min(max(self, limits.lowerBound), limits.upperBound)
    }
}
