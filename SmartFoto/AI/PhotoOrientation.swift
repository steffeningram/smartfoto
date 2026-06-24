import Foundation
import CoreGraphics

/// Orientation of a photo or a layout slot. Pure value-type helper used by the
/// auto-layout planner; no Vision/AppKit dependency.
enum PhotoOrientation {
    case portrait, landscape, square

    /// Stable sort order: portrait < square < landscape.
    var rank: Int { switch self { case .portrait: return 0; case .square: return 1; case .landscape: return 2 } }

    /// Classifies an aspect ratio (width / height). Ratios within
    /// `squareTolerance` of 1.0 are treated as square.
    static func classify(aspect: Double, squareTolerance: Double = 0.12) -> PhotoOrientation {
        guard aspect > 0 else { return .square }
        if abs(aspect - 1.0) <= squareTolerance { return .square }
        return aspect < 1.0 ? .portrait : .landscape
    }

    /// The real width/height aspect of a normalized slot on a page of the given
    /// aspect (pageWidth / pageHeight).
    static func slotAspect(_ rect: CGRect, pageAspect: Double) -> Double {
        guard rect.height > 0, pageAspect > 0 else { return 1.0 }
        return (Double(rect.width) / Double(rect.height)) * pageAspect
    }

    /// The orientation of each slot, in order.
    static func signature(_ rects: [CGRect], pageAspect: Double) -> [PhotoOrientation] {
        rects.map { classify(aspect: slotAspect($0, pageAspect: pageAspect)) }
    }
}
