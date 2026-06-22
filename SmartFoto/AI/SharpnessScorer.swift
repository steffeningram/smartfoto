import Foundation

/// Pure sharpness scoring from a grayscale buffer (row-major, values 0…1).
///
/// Uses the variance of the discrete Laplacian — the standard "is this in
/// focus?" metric. A flat region has ~0 variance; crisp edges produce high
/// variance. `PhotoAnalyzer` downsamples each photo to a small grayscale
/// buffer and calls in here, keeping all the math unit-testable.
enum SharpnessScorer {

    /// Variance of the 4-neighbour Laplacian over interior pixels.
    static func laplacianVariance(gray: [Double], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, gray.count == width * height else { return 0 }
        var lap: [Double] = []
        lap.reserveCapacity((width - 2) * (height - 2))
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let c = gray[y * width + x]
                let up = gray[(y - 1) * width + x]
                let down = gray[(y + 1) * width + x]
                let left = gray[y * width + (x - 1)]
                let right = gray[y * width + (x + 1)]
                lap.append(up + down + left + right - 4 * c)
            }
        }
        guard !lap.isEmpty else { return 0 }
        let mean = lap.reduce(0, +) / Double(lap.count)
        let variance = lap.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(lap.count)
        return variance
    }

    /// Maps Laplacian variance to a bounded 0…1 sharpness score. The knee
    /// constant maps "moderately sharp" content to ~0.5; very crisp edges
    /// saturate toward 1.
    static func normalized(gray: [Double], width: Int, height: Int) -> Double {
        let v = laplacianVariance(gray: gray, width: width, height: height)
        let knee = 0.05
        return v / (v + knee)
    }
}
