import Foundation
import CoreGraphics

/// On-device quality signals computed for a single photo by `PhotoAnalyzer`.
/// All values are normalised to a 0…1 range unless noted, so `PhotoScoring`
/// can combine them without per-field calibration.
struct PhotoMetrics: Equatable {
    /// Laplacian-variance sharpness, normalised to 0…1 (1 = very sharp).
    var sharpness: Double
    /// Number of detected faces.
    var faceCount: Int
    /// Total fraction of the image area covered by face bounding boxes (0…1).
    var faceAreaFraction: Double
    /// Fraction of the image covered by the salient region(s) (0…1).
    var saliencyCoverage: Double
    /// Image resolution in megapixels (NOT normalised — raw MP).
    var megapixels: Double

    static let zero = PhotoMetrics(
        sharpness: 0, faceCount: 0, faceAreaFraction: 0,
        saliencyCoverage: 0, megapixels: 0
    )
}

/// The minimal, Vision-free record the layout planner consumes. Carrying only
/// id + date + score keeps `AutoLayoutPlanner` and its tests free of any
/// AppKit/Vision dependency.
struct ScoredAsset: Equatable {
    let assetID: UUID
    let captureDate: Date?
    /// Composite 0…1 quality score from `PhotoScoring.composite`.
    let score: Double
    /// Source image aspect ratio (width / height); 1.0 if unknown.
    var imageAspect: Double = 1.0
    /// Subject focal point (normalized 0–1, top-left origin) for smart cropping.
    var focalPoint: CGPoint?

    init(assetID: UUID, captureDate: Date?, score: Double,
         imageAspect: Double = 1.0, focalPoint: CGPoint? = nil) {
        self.assetID = assetID
        self.captureDate = captureDate
        self.score = score
        self.imageAspect = imageAspect
        self.focalPoint = focalPoint
    }
}

/// Tunables for the auto-build pipeline.
struct AutoLayoutOptions: Equatable {
    /// Maximum photos placed on a single page (each spread has two pages).
    var maxPhotosPerPage: Int = 4
    /// Minimum interior spreads to keep (Blurb requires ≥20 interior pages).
    var minInteriorSpreads: Int = 10
    /// Photos scoring below this are dropped as low quality.
    var minQualityScore: Double = 0.25
    /// Capture-date gap (seconds) above which a new scene starts.
    var sceneGapSeconds: TimeInterval = 30 * 60
    /// Feature-print distance below which two photos are treated as duplicates.
    /// Calibrated for the Euclidean (L2) distance between Vision's L2-normalized
    /// image feature prints; revisit if the feature-print format changes.
    var duplicateDistanceThreshold: Float = 0.35

    static let `default` = AutoLayoutOptions()
}

/// Why a photo was excluded from the generated book.
enum DropReason: Equatable {
    /// A near-duplicate of the kept photo with this id (higher-scored sibling).
    case duplicate(of: UUID)
    /// Composite score fell below `AutoLayoutOptions.minQualityScore`.
    case lowQuality(score: Double)
}
