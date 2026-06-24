import Foundation
import CoreGraphics

/// Computes the crop transform that keeps a photo's focal point in frame while
/// fully covering its slot. Pure; relies only on `CanvasGeometry` math.
enum SmartCrop {
    /// - Parameters:
    ///   - focalPoint: normalized 0–1, top-left origin. `nil` → centered (identity).
    ///   - imageAspect: source width / height.
    ///   - slotAspect: destination slot width / height (real, page-aware).
    static func transform(focalPoint: CGPoint?, imageAspect: Double, slotAspect: Double) -> PhotoTransform {
        guard let f = focalPoint, imageAspect > 0, slotAspect > 0 else { return .identity }
        let imageSize = CGSize(width: max(imageAspect, 1e-4), height: 1)
        let slotSize  = CGSize(width: max(slotAspect, 1e-4), height: 1)
        let fill = CanvasGeometry.sourceRect(transform: .identity, imagePixelSize: imageSize, frameSize: slotSize)
        let halfW = fill.width / 2.0
        let halfH = fill.height / 2.0
        let rawOffsetX = halfW > 0 ? (0.5 - Double(f.x)) * imageSize.width  / halfW : 0
        let rawOffsetY = halfH > 0 ? (0.5 - Double(f.y)) * imageSize.height / halfH : 0
        let candidate = PhotoTransform(scale: 1.0, offsetX: rawOffsetX, offsetY: rawOffsetY)
        return CanvasGeometry.clampedTransform(candidate, imagePixelSize: imageSize, frameSize: slotSize)
    }
}
