import Foundation
import CoreGraphics

/// Metadata for a photo asset imported into the book project.
///
/// The actual image data is stored in the `.smartfoto` package under
/// `Assets/<relativePath>`, with a lower-resolution thumbnail at
/// `Thumbnails/<thumbnailRelativePath>`.
struct Asset: Codable, Identifiable {

    // MARK: - Properties

    let id: UUID
    /// The original file name as imported (e.g. `"IMG_1234.jpg"`).
    var originalFileName: String
    /// Path relative to the `Assets/` directory inside the package.
    var relativePath: String
    /// Path relative to the `Thumbnails/` directory inside the package.
    var thumbnailRelativePath: String
    /// Native pixel width of the original image.
    var pixelWidth: Int
    /// Native pixel height of the original image.
    var pixelHeight: Int
    /// EXIF or TIFF capture date, if available.
    var captureDate: Date?

    /// Composite 0…1 quality score from on-device analysis, computed at import
    /// time and persisted. `nil` for assets imported before analysis existed
    /// (the auto-build pipeline re-derives a score on demand for those).
    var qualityScore: Double?

    /// Vision feature-print vector (raw floats) used for near-duplicate
    /// detection. Persisted so Auto Build needs no re-analysis. `nil` if the
    /// asset has not been analysed.
    var featurePrint: [Float]?

    /// Subject focal point (normalized 0–1, top-left origin) for smart cropping.
    /// Computed at import from faces → saliency. `nil` → center crop.
    var focalPoint: CGPoint?

    /// SHA-256 hex digest of the original file bytes, used to skip duplicate
    /// re-imports. Optional so documents saved before this field decode cleanly.
    var contentHash: String?

    /// Vision's aesthetics rating (−1…1, macOS 15+), folded into `qualityScore`.
    /// `nil` when unavailable (older macOS or older analysis).
    var aestheticScore: Double?

    /// Capture quality (0…1) of the faces in the photo, area-weighted — low when
    /// eyes are closed or a face is blurred. Breaks ties within a burst.
    /// `nil` when the photo has no faces or wasn't analysed for it.
    var faceQuality: Double?

    /// The `PhotoAnalyzer.analysisVersion` that produced the fields above.
    /// `nil` for photos analysed before versioning (version 1).
    var analysisVersion: Int?

    /// True when the persisted analysis is missing or older than the current
    /// analyser, so Auto Build should re-analyse the thumbnail (once).
    var needsAnalysis: Bool {
        qualityScore == nil || (analysisVersion ?? 1) < PhotoAnalyzer.analysisVersion
    }

    // MARK: - Initialiser

    init(id: UUID = UUID(),
         originalFileName: String,
         relativePath: String,
         thumbnailRelativePath: String,
         pixelWidth: Int,
         pixelHeight: Int,
         captureDate: Date? = nil,
         qualityScore: Double? = nil,
         featurePrint: [Float]? = nil,
         focalPoint: CGPoint? = nil,
         contentHash: String? = nil) {
        self.id = id
        self.originalFileName = originalFileName
        self.relativePath = relativePath
        self.thumbnailRelativePath = thumbnailRelativePath
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.captureDate = captureDate
        self.qualityScore = qualityScore
        self.featurePrint = featurePrint
        self.focalPoint = focalPoint
        self.contentHash = contentHash
    }

    // MARK: - DPI Calculation

    /// Returns the effective DPI when this asset fills a frame of the given physical dimensions.
    ///
    /// - Parameters:
    ///   - frameWidthInches:  The print width of the frame in inches.
    ///   - frameHeightInches: The print height of the frame in inches.
    /// - Returns: The lower of the horizontal and vertical DPI values, or `nil` if any dimension is zero.
    ///
    /// A DPI of 300 or above is considered press-ready for Blurb books.
    func placedDPI(frameWidthInches: Double, frameHeightInches: Double) -> Double? {
        guard frameWidthInches > 0, frameHeightInches > 0 else { return nil }
        let horizontalDPI = Double(pixelWidth) / frameWidthInches
        let verticalDPI   = Double(pixelHeight) / frameHeightInches
        return min(horizontalDPI, verticalDPI)
    }
}
