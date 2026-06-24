import Foundation
import CoreGraphics

/// Procedural "justified rows" layout: packs photos into rows scaled to a shared
/// height, each slot's width proportional to its photo's aspect ratio, so every
/// photo lands in a slot close to its own shape (minimal crop) for any count or
/// orientation mix. Pure value-type helper.
enum JustifiedRowsLayout {

    /// Normalized (0–1) slot rects, one per input aspect, inset with the standard
    /// page margin + gutter. `aspects` are photo width/height ratios.
    static func slots(aspects: [Double],
                      pageAspect: Double,
                      margin: Double = LayoutTemplate.defaultMargin,
                      gutter: Double = LayoutTemplate.defaultGutter) -> [CGRect] {
        let n = aspects.count
        guard n > 0 else { return [] }
        let pa = pageAspect > 0 ? pageAspect : 1.0

        let rowCount = max(1, Int(Double(n).squareRoot().rounded()))
        let rows = partition(count: n, into: rowCount)

        var idx = 0
        var rowHeights: [Double] = []
        var rowAspects: [[Double]] = []
        for r in rows {
            let slice = Array(aspects[idx ..< idx + r]); idx += r
            let sum = max(slice.reduce(0, +), 1e-6)
            rowHeights.append(pa / sum)
            rowAspects.append(slice)
        }
        let totalH = max(rowHeights.reduce(0, +), 1e-6)
        let scale = 1.0 / totalH

        var raw: [CGRect] = []
        var y = 0.0
        for (row, slice) in rowAspects.enumerated() {
            let h = rowHeights[row] * scale
            let sum = max(slice.reduce(0, +), 1e-6)
            var x = 0.0
            for a in slice {
                let w = a / sum
                raw.append(CGRect(x: x, y: y, width: w, height: h))
                x += w
            }
            y += h
        }
        return inset(raw, margin: margin, gutter: gutter)
    }

    /// Splits `count` items into `parts` contiguous, near-equal group sizes.
    private static func partition(count: Int, into parts: Int) -> [Int] {
        let p = max(1, min(parts, count))
        let base = count / p, rem = count % p
        return (0..<p).map { $0 < rem ? base + 1 : base }
    }

    /// Same edge/gutter inset as `LayoutTemplate.tiled`: a page-edge gets `margin`,
    /// an interior edge gets half the gutter.
    private static func inset(_ raw: [CGRect], margin: Double, gutter: Double) -> [CGRect] {
        let eps = 1e-6, half = gutter / 2
        return raw.map { r in
            let left   = r.minX <= eps     ? margin : half
            let top    = r.minY <= eps     ? margin : half
            let right  = r.maxX >= 1 - eps ? margin : half
            let bottom = r.maxY >= 1 - eps ? margin : half
            return CGRect(x: r.minX + left, y: r.minY + top,
                          width:  max(0.0001, r.width  - left - right),
                          height: max(0.0001, r.height - top - bottom))
        }
    }
}
