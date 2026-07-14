import Foundation
import CoreGraphics

// MARK: - Enums

/// The style of cover for a Blurb book.
enum CoverType: String, Codable, CaseIterable, Identifiable {
    case softcover
    case hardcoverImageWrap
    case hardcoverDustJacket

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .softcover:             return "Softcover"
        case .hardcoverImageWrap:    return "Hardcover Image Wrap"
        case .hardcoverDustJacket:   return "Hardcover Dust Jacket"
        }
    }
}

/// The paper stock for a Blurb book.
enum PaperType: String, Codable, CaseIterable, Identifiable {
    case standard
    case premiumLustre
    case premiumMatte
    case proLine
    case layFlat

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard:      return "Standard"
        case .premiumLustre: return "Premium Lustre"
        case .premiumMatte:  return "Premium Matte"
        case .proLine:       return "Pro Line"
        case .layFlat:       return "Lay Flat"
        }
    }
}

// MARK: - BookSpec

/// The physical specification of a photo book: which Blurb format, cover type and paper.
struct BookSpec: Codable, Equatable {

    // MARK: - Properties

    /// References a `BlurbSize.id` in `BlurbCatalog`.
    var blurbSizeID: String
    var coverType: CoverType
    var paperType: PaperType

    // MARK: - Initialiser

    init(blurbSizeID: String = "standard-portrait-8x10",
         coverType: CoverType = .softcover,
         paperType: PaperType = .standard) {
        self.blurbSizeID = blurbSizeID
        self.coverType = coverType
        self.paperType = paperType
    }

    // MARK: - Blurb Limits

    /// Minimum number of interior pages for any Blurb book.
    static let minPages: Int = 20

    /// Maximum number of pages for this spec's paper type, or a high default if unknown.
    func maxPages() -> Int {
        BlurbCatalog.shared.size(for: blurbSizeID)?.maxPagesByPaper[paperType.rawValue] ?? 440
    }

    /// Returns `true` when `count` is a valid page count: even, at least `minPages`,
    /// and no more than the maximum for the current paper type.
    func isValidPageCount(_ count: Int) -> Bool {
        guard count >= BookSpec.minPages else { return false }
        guard count.isMultiple(of: 2) else { return false }
        return count <= maxPages()
    }

    /// Returns a human-readable violation string if `count` is invalid, or `nil` if valid.
    func pageCountViolation(for count: Int) -> String? {
        // Check order matches `isValidPageCount` so the surfaced message reflects
        // the primary violation (e.g. an odd count over the max reads as "even",
        // not "maximum").
        if count < BookSpec.minPages { return "Minimum \(BookSpec.minPages) pages required" }
        if !count.isMultiple(of: 2) { return "Page count must be even" }
        if count > maxPages() { return "Maximum \(maxPages()) pages for \(paperType.displayName)" }
        return nil
    }

    // MARK: - Derived Dimensions

    /// Trim size in inches, looked up from BlurbCatalog.
    var trimSize: CGSize {
        guard let s = BlurbCatalog.shared.size(for: blurbSizeID) else {
            return CGSize(width: 8.0, height: 10.0)
        }
        return CGSize(width: s.trimWidthInches, height: s.trimHeightInches)
    }

    /// Bleed amount in inches.
    var bleed: Double {
        BlurbCatalog.shared.size(for: blurbSizeID)?.bleedInches ?? 0.125
    }

    /// Safe-margin inset in inches.
    var safeMargin: Double {
        BlurbCatalog.shared.size(for: blurbSizeID)?.safeMarginInches ?? 0.25
    }
}

// MARK: - Catalog coercion

extension BookSpec {
    /// Snaps `coverType`/`paperType` to values the current Blurb size supports
    /// (unknown size IDs leave the spec unchanged, matching the inspector's
    /// permissive picker fallback).
    mutating func coerceToSupportedOptions(catalog: BlurbCatalog = .shared) {
        guard let size = catalog.size(for: blurbSizeID) else { return }
        let covers = CoverType.allCases.filter { size.supportedCoverTypes.contains($0.rawValue) }
        if !covers.contains(coverType) { coverType = covers.first ?? .softcover }
        let papers = PaperType.allCases.filter { size.supportedPaperTypes.contains($0.rawValue) }
        if !papers.contains(paperType) { paperType = papers.first ?? .standard }
    }
}
