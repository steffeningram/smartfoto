import CoreGraphics
import Foundation

// MARK: - PreflightIssue

/// A single finding produced by the export preflight check.
struct PreflightIssue: Identifiable, Equatable {

    enum Severity: String, Equatable {
        case info
        case warning
        case error

        /// Higher rank sorts first (errors before warnings before info).
        var rank: Int {
            switch self {
            case .error:   return 2
            case .warning: return 1
            case .info:    return 0
            }
        }
    }

    /// What the issue is about — drives grouping/icons in the soft-proof review.
    enum Kind: String, Equatable {
        case pageCount
        case dpi
        case safeMargin
        case cover
        case info
    }

    let id: UUID
    let severity: Severity
    let message: String
    /// Human-facing page number (1-based interior page), if the issue is tied to a page.
    let pageIndex: Int?
    /// The offending asset, if any — lets the review show a thumbnail.
    let assetID: UUID?
    let kind: Kind

    init(severity: Severity,
         message: String,
         kind: Kind = .info,
         pageIndex: Int? = nil,
         assetID: UUID? = nil) {
        self.id = UUID()
        self.severity = severity
        self.message = message
        self.kind = kind
        self.pageIndex = pageIndex
        self.assetID = assetID
    }
}

// MARK: - ExportPreflight

/// Pure, stateless preflight checker for the export pipeline.
///
/// All methods are static so they can be called without creating an instance,
/// and the logic is free of AppKit/UIKit so it can be unit-tested directly.
///
/// ### What is checked
///
/// 1. **Page count** — interior page count must be even, ≥ `BookSpec.minPages`,
///    and ≤ `BookSpec.maxPages()`. Uses `spec.pageCountViolation(for:)`.
///
/// 2. **Image DPI** — for each placed `PhotoFrame` that has an asset, compute
///    the effective DPI using `Asset.placedDPI(frameWidthInches:frameHeightInches:)`.
///    The frame's physical size is `(normalizedWidth * trimWidthInches,
///    normalizedHeight * trimHeightInches)`. Warn when DPI < 300.
///
/// 3. **Safe-margin violations** — warn when a `TextElement`'s normalized rect
///    or a non-full-bleed `PhotoFrame`'s normalized rect extends outside the
///    safe-margin area. A frame whose normalized rect precisely matches [0,1]×[0,1]
///    (i.e. full-bleed) is exempt since it is intentionally designed to bleed.
///
/// 4. **Cover spread** — warn if there is no cover spread in the project.
///    Warn if the cover spread's front page (rightPage) or back page (leftPage)
///    has no placed images and no text. Optionally note the computed spine width
///    for the user's reference.
///
enum ExportPreflight {

    // MARK: - Public API

    /// Runs all preflight checks and returns a list of issues (possibly empty).
    ///
    /// - Parameters:
    ///   - project:  The `BookProject` to check.
    ///   - spreads:  The interior-only spreads that will be exported (cover already excluded).
    ///   - assetMap: Dictionary mapping `Asset.id → Asset` for quick lookup.
    /// - Returns: Array of `PreflightIssue` values sorted errors-first.
    static func run(
        project: BookProject,
        interiorSpreads: [Spread],
        assetMap: [UUID: Asset]
    ) -> [PreflightIssue] {
        var issues: [PreflightIssue] = []

        issues += checkPageCount(
            spec: project.spec,
            interiorSpreads: interiorSpreads
        )

        let trimW = project.spec.trimSize.width
        let trimH = project.spec.trimSize.height
        let safeMargin = project.spec.safeMargin

        for (spreadIdx, spread) in interiorSpreads.enumerated() {
            // 1-based interior page numbers: spread 0 → pages 1 & 2, etc.
            let pages = [(spread.leftPage, spreadIdx * 2 + 1),
                         (spread.rightPage, spreadIdx * 2 + 2)]
            for (page, pageNumber) in pages {
                issues += checkImageDPI(
                    page: page,
                    assetMap: assetMap,
                    trimWidthInches: trimW,
                    trimHeightInches: trimH,
                    spacing: project.spacing,
                    pageIndex: pageNumber
                )
                issues += checkSafeMarginViolations(
                    page: page,
                    safeMarginNormalized: safeMarginNormalized(
                        safeMarginInches: safeMargin,
                        trimWidthInches: trimW,
                        trimHeightInches: trimH
                    ),
                    spacing: project.spacing,
                    pageIndex: pageNumber
                )
            }
        }

        // Cover checks.
        issues += checkCoverSpread(project: project, interiorSpreads: interiorSpreads)

        // Sort by severity: errors first, then warnings, then info.
        return issues.sorted { $0.severity.rank > $1.severity.rank }
    }

    // MARK: - Page Count

    /// Returns an error issue if the interior page count violates `BookSpec` rules.
    static func checkPageCount(
        spec: BookSpec,
        interiorSpreads: [Spread]
    ) -> [PreflightIssue] {
        let pageCount = interiorSpreads.count * 2
        if let violation = spec.pageCountViolation(for: pageCount) {
            return [PreflightIssue(severity: .error, message: violation)]
        }
        return []
    }

    // MARK: - Image DPI

    /// Returns warning issues for any placed photo whose effective DPI is below 300.
    static func checkImageDPI(
        page: Page,
        assetMap: [UUID: Asset],
        trimWidthInches: Double,
        trimHeightInches: Double,
        spacing: PageSpacing = .normal,
        pageIndex: Int? = nil
    ) -> [PreflightIssue] {
        var issues: [PreflightIssue] = []

        for frame in page.frames {
            guard let assetID = frame.assetID,
                  let asset = assetMap[assetID] else { continue }

            // Map slot index to the page's normalized frame rect (custom rects on
            // procedural pages, else the template's).
            guard let normRect = page.normalizedSlotRect(frame.slotIndex, spacing: spacing) else { continue }

            // Physical frame size in inches.
            let frameWidthInches  = normRect.width  * trimWidthInches
            let frameHeightInches = normRect.height * trimHeightInches

            guard let dpi = effectiveDPI(
                frame: frame,
                asset: asset,
                frameWidthInches: frameWidthInches,
                frameHeightInches: frameHeightInches
            ) else { continue }

            if dpi < 300.0 {
                let dpiString = String(format: "%.0f", dpi)
                issues.append(PreflightIssue(
                    severity: .warning,
                    message: "Image \"\(asset.originalFileName)\" placed at \(dpiString) DPI " +
                             "(below recommended 300 DPI)",
                    kind: .dpi,
                    pageIndex: pageIndex,
                    assetID: assetID
                ))
            }
        }

        return issues
    }

    /// Effective print DPI of a placed photo **accounting for its crop/zoom**: only
    /// the pixels actually visible through the frame count, so zooming in (a tighter
    /// crop) correctly lowers the DPI. Returns the more conservative of the two axes.
    static func effectiveDPI(
        frame: PhotoFrame,
        asset: Asset,
        frameWidthInches: Double,
        frameHeightInches: Double
    ) -> Double? {
        guard frameWidthInches > 0, frameHeightInches > 0,
              asset.pixelWidth > 0, asset.pixelHeight > 0 else { return nil }

        let imagePixelSize = CGSize(width: CGFloat(asset.pixelWidth),
                                    height: CGFloat(asset.pixelHeight))
        let src = CanvasGeometry.sourceRect(
            transform: frame.transform,
            imagePixelSize: imagePixelSize,
            frameSize: CGSize(width: frameWidthInches, height: frameHeightInches)
        )
        guard src.width > 0, src.height > 0 else { return nil }

        let dpiX = Double(src.width)  / frameWidthInches
        let dpiY = Double(src.height) / frameHeightInches
        return min(dpiX, dpiY)
    }

    // MARK: - Safe-Margin Violations

    /// Returns warning issues for text boxes or non-full-bleed photo frames that
    /// extend outside the safe-margin area.
    ///
    /// The safe-margin area in normalized space is the inset:
    ///   `(safeX, safeY, 1-2*safeX, 1-2*safeY)`
    /// where `safeX = safeMarginInches / trimWidthInches`
    /// and   `safeY = safeMarginInches / trimHeightInches`.
    ///
    /// Since the trim dimensions differ in width and height, we use a struct that
    /// carries both axes.
    static func checkSafeMarginViolations(
        page: Page,
        safeMarginNormalized: SafeMarginNormalized,
        spacing: PageSpacing = .normal,
        pageIndex: Int? = nil
    ) -> [PreflightIssue] {
        var issues: [PreflightIssue] = []
        let safeRect = safeMarginNormalized.safeRect

        // Check text elements.
        for text in page.texts {
            let r = text.rect.cgRect
            if !safeRect.contains(r) {
                issues.append(PreflightIssue(
                    severity: .warning,
                    message: "Text \"\(text.string.prefix(20))\" is outside the safe-margin area",
                    kind: .safeMargin,
                    pageIndex: pageIndex
                ))
            }
        }

        // Check photo frames that are NOT full-bleed.
        // A full-bleed frame is defined as one whose normalized rect equals [0,1]×[0,1].
        for frame in page.frames {
            // Only warn about frames that actually contain a photo — an empty
            // slot has no content that could be clipped by the trim.
            guard frame.assetID != nil else { continue }
            guard let normRect = page.normalizedSlotRect(frame.slotIndex, spacing: spacing) else { continue }
            let isFullBleed = (normRect.minX <= 0.0 && normRect.minY <= 0.0 &&
                               normRect.maxX >= 1.0 && normRect.maxY >= 1.0)
            if !isFullBleed && !safeRect.contains(normRect) {
                issues.append(PreflightIssue(
                    severity: .warning,
                    message: "A photo frame is outside the safe-margin area",
                    kind: .safeMargin,
                    pageIndex: pageIndex,
                    assetID: frame.assetID
                ))
            }
        }

        return issues
    }

    // MARK: - Cover Spread

    /// Checks that the project has a cover spread and that the front/back panels
    /// are not completely empty (no images AND no text).
    ///
    /// An empty cover spread will still export (producing a white cover), but it
    /// is almost certainly a user oversight, so we warn.
    ///
    /// Also emits a notice-level warning with the computed spine width so the user
    /// can sanity-check it against Blurb's official cover spec calculator.
    ///
    /// - Parameters:
    ///   - project:          The full `BookProject` (all spreads).
    ///   - interiorSpreads:  The non-cover spreads (used to derive page count for spine).
    /// - Returns: Zero or more `PreflightIssue` values.
    static func checkCoverSpread(
        project: BookProject,
        interiorSpreads: [Spread]
    ) -> [PreflightIssue] {
        var issues: [PreflightIssue] = []

        guard let coverSpread = project.spreads.first(where: { $0.isCover }) else {
            issues.append(PreflightIssue(
                severity: .warning,
                message: "No cover spread found. A cover PDF will not be exported."
            ))
            return issues
        }

        // Check whether front or back pages are entirely empty.
        if isPageEmpty(coverSpread.rightPage) {
            issues.append(PreflightIssue(
                severity: .warning,
                message: "The front cover page has no images or text."
            ))
        }
        if isPageEmpty(coverSpread.leftPage) {
            issues.append(PreflightIssue(
                severity: .warning,
                message: "The back cover page has no images or text."
            ))
        }

        // Inform the user of the computed spine width so they can verify it.
        // The caliper constants are approximate — marked TODO-calibrate in CoverGeometry.
        let pageCount = interiorSpreads.count * 2
        let spineInches = CoverGeometry.spineWidthInches(
            pageCount: pageCount,
            paperType: project.spec.paperType,
            coverType: project.spec.coverType
        )
        let spineFormatted = String(format: "%.3f", spineInches)
        issues.append(PreflightIssue(
            severity: .info,
            message: "Computed spine width: \(spineFormatted)\" " +
                     "(approximate — verify against Blurb's Cover Spec Calculator)."
        ))

        return issues
    }

    /// Returns `true` when a page has no placed photos with assets and no text elements.
    static func isPageEmpty(_ page: Page) -> Bool {
        let hasPlacedPhoto = page.frames.contains { $0.assetID != nil }
        let hasText        = !page.texts.isEmpty
        return !hasPlacedPhoto && !hasText
    }

    // MARK: - Helpers

    /// Normalized safe margin: per-axis fractions of the trim size.
    struct SafeMarginNormalized {
        let x: Double  // safeMarginInches / trimWidthInches
        let y: Double  // safeMarginInches / trimHeightInches

        /// The safe-margin rect in [0,1]×[0,1] page space.
        var safeRect: CGRect {
            CGRect(x: x, y: y, width: 1.0 - 2 * x, height: 1.0 - 2 * y)
        }
    }

    static func safeMarginNormalized(
        safeMarginInches: Double,
        trimWidthInches: Double,
        trimHeightInches: Double
    ) -> SafeMarginNormalized {
        SafeMarginNormalized(
            x: trimWidthInches  > 0 ? safeMarginInches / trimWidthInches  : 0,
            y: trimHeightInches > 0 ? safeMarginInches / trimHeightInches : 0
        )
    }
}
