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
    /// Vision's aesthetics rating, −1…1 (macOS 15+); `nil` when unavailable.
    var aesthetic: Double? = nil
    /// Area-weighted face capture quality, 0…1; `nil` when there are no faces.
    var faceQuality: Double? = nil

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
    /// Original file name, used when sorting the book by name.
    var name: String = ""

    init(assetID: UUID, captureDate: Date?, score: Double,
         imageAspect: Double = 1.0, focalPoint: CGPoint? = nil, name: String = "") {
        self.assetID = assetID
        self.captureDate = captureDate
        self.score = score
        self.imageAspect = imageAspect
        self.focalPoint = focalPoint
        self.name = name
    }
}

/// How the book's photos are ordered (and whether date-scene grouping applies).
enum BookSortOrder: String, CaseIterable, Equatable, Codable {
    case date    // chronological scene grouping (capture date)
    case name    // flat order by original file name
    case quality // flat order by descending quality score
}

/// Tunables for the auto-build pipeline.
struct AutoLayoutOptions: Equatable {
    /// Allowed photo counts per page; the planner mixes sizes from this set.
    /// Sorted/deduped non-empty in practice; default mirrors the prior 1–4 behavior.
    var allowedPageSizes: [Int] = [1, 2, 3, 4]
    /// Desired total interior page count; the planner adapts density to approximate
    /// it (page count is the goal). `nil` keeps the legacy varied-per-scene behavior.
    var targetPageCount: Int? = nil
    /// Overall book ordering.
    var sortOrder: BookSortOrder = .date
    /// Minimum interior spreads to keep (Blurb requires ≥20 interior pages).
    var minInteriorSpreads: Int = 10
    /// Photos scoring below this are dropped as low quality.
    var minQualityScore: Double = 0.25
    /// Capture-date gap (seconds) above which a new scene starts.
    var sceneGapSeconds: TimeInterval = 30 * 60
    /// Feature-print distance below which a photo is left out as a repeat of a
    /// better neighbouring shot (see `SimilarPhotos`); 0 keeps every photo.
    /// Calibrated for the Euclidean (L2) distance between Vision's L2-normalized
    /// image feature prints; revisit if the feature-print format changes.
    var duplicateDistanceThreshold: Float = SimilarPhotos.default
    /// Give standout photos (well above their scene's typical score) a page
    /// of their own, when single-photo pages are allowed.
    var heroPages: Bool = true
    /// Put the best photo on the front cover when the cover is empty.
    var fillCover: Bool = true
    /// The book's page spacing, so smart crops fit the slots as drawn.
    var pageSpacing: PageSpacing = .normal

    /// Largest allowed page size; never below 1. Derived from `allowedPageSizes`.
    var maxPhotosPerPage: Int { allowedPageSizes.max() ?? 1 }

    static let `default` = AutoLayoutOptions()
}

/// Why a photo was excluded from the generated book.
enum DropReason: Equatable {
    /// A near-duplicate of the kept photo with this id (higher-scored sibling).
    case duplicate(of: UUID)
    /// Composite score fell below `AutoLayoutOptions.minQualityScore`.
    case lowQuality(score: Double)
}
