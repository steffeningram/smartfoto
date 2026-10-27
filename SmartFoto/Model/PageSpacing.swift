import Foundation
import CoreGraphics

/// How much white space a book's layouts leave around the page edge and
/// between photos. Applies to every templated and auto-built page.
///
/// Slot rects are stored laid out at the built-in spacing
/// (`LayoutTemplate.defaultMargin` / `defaultGutter`), and that inset is
/// deterministic — an edge on the page border gets the margin, an interior
/// edge half the gutter — so any stored rect can be re-spaced when it is used
/// without changing the document. Full-bleed edges (at 0 or 1) stay full bleed.
enum PageSpacing: String, Codable, CaseIterable {
    case tight, normal, airy

    var title: String {
        switch self {
        case .tight:  return "Tight"
        case .normal: return "Normal"
        case .airy:   return "Airy"
        }
    }

    /// Page edge → outer photos, in normalised page units.
    var margin: Double {
        switch self {
        case .tight:  return 0.022
        case .normal: return LayoutTemplate.defaultMargin
        case .airy:   return 0.075
        }
    }

    /// Between two neighbouring photos, in normalised page units.
    var gutter: Double {
        switch self {
        case .tight:  return 0.010
        case .normal: return LayoutTemplate.defaultGutter
        case .airy:   return 0.048
        }
    }

    /// `rect` (laid out at normal spacing) with this spacing instead.
    func respaced(_ rect: CGRect) -> CGRect {
        guard self != .normal else { return rect }
        let m0 = LayoutTemplate.defaultMargin, g0 = LayoutTemplate.defaultGutter
        let eps = 1e-6
        func low(_ v: Double) -> Double {
            if v <= eps { return 0 }                      // full bleed
            if abs(v - m0) < eps { return margin }        // page border
            return v - g0 / 2 + gutter / 2                // interior
        }
        func high(_ v: Double) -> Double {
            if v >= 1 - eps { return 1 }
            if abs(v - (1 - m0)) < eps { return 1 - margin }
            return v + g0 / 2 - gutter / 2
        }
        let x0 = low(Double(rect.minX)), x1 = high(Double(rect.maxX))
        let y0 = low(Double(rect.minY)), y1 = high(Double(rect.maxY))
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }
}
