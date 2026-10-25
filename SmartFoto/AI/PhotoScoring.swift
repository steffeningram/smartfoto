import Foundation

/// Pure composite quality score (0…1) combining the on-device signals in
/// `PhotoMetrics`. Weights are deliberately simple and sum to 1; tune by
/// adjusting the constants here (covered by `PhotoScoringTests`).
enum PhotoScoring {

    static func composite(_ m: PhotoMetrics) -> Double {
        // Sharpness dominates — out-of-focus shots are the most common reject.
        let sharpness = clamp(m.sharpness)

        // Face presence: a visible, reasonably-sized face is a strong "keeper"
        // signal. Cap the area contribution so a single huge face ≈ a group.
        let faceSignal = m.faceCount > 0 ? clamp(0.4 + min(m.faceAreaFraction, 0.3) / 0.3 * 0.6) : 0

        // Saliency focus: a well-composed shot has a clear subject covering a
        // meaningful but not overwhelming fraction. Peak around 0.4 coverage.
        let focus = 1.0 - min(1.0, abs(clamp(m.saliencyCoverage) - 0.4) / 0.4)

        // Resolution adequacy: ramps to full credit by ~8 MP.
        let resolution = clamp(m.megapixels / 8.0)

        // Vision's aesthetics model (macOS 15+) tells a soft-focus detail shot
        // from a blurred mistake, which Laplacian sharpness on a thumbnail
        // can't; when present it carries the most weight. It is a ranking
        // signal: the other terms keep an ordinary photo above the quality gate.
        if let aesthetic = m.aesthetic {
            let score = 0.45 * clamp((aesthetic + 1) / 2)
                      + 0.20 * sharpness
                      + 0.15 * faceSignal
                      + 0.10 * focus
                      + 0.10 * resolution
            return clamp(score)
        }

        let score = 0.45 * sharpness
                  + 0.25 * faceSignal
                  + 0.15 * focus
                  + 0.15 * resolution
        return clamp(score)
    }

    private static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
}
