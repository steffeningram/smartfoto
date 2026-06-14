import Foundation

// MARK: - BlurbSize

/// Specification for a single Blurb book format.
struct BlurbSize: Codable, Identifiable {
    var id: String
    var displayName: String
    var trimWidthInches: Double
    var trimHeightInches: Double
    var bleedInches: Double
    var safeMarginInches: Double
    /// Raw string values matching `CoverType.rawValue`.
    var supportedCoverTypes: [String]
    /// Raw string values matching `PaperType.rawValue`.
    var supportedPaperTypes: [String]
    /// Maximum page counts keyed by `PaperType.rawValue`.
    var maxPagesByPaper: [String: Int]
}

// MARK: - BlurbCatalog

/// Loads and vends Blurb book size specifications from the bundled JSON resource.
///
/// Usage: `BlurbCatalog.shared.sizes` or `BlurbCatalog.shared.size(id:)`
final class BlurbCatalog {

    // MARK: - Singleton

    static let shared = BlurbCatalog()

    // MARK: - Public Properties

    /// All available Blurb sizes, in the order they appear in `BlurbSizes.json`.
    private(set) var sizes: [BlurbSize]

    // MARK: - Initialiser

    private init() {
        guard
            let url  = Bundle.main.url(forResource: "BlurbSizes", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else {
            sizes = []
            return
        }
        sizes = (try? JSONDecoder().decode([BlurbSize].self, from: data)) ?? []
    }

    // MARK: - Lookup

    /// Returns the `BlurbSize` with the given identifier, or `nil` if not found.
    func size(id: String) -> BlurbSize? {
        sizes.first { $0.id == id }
    }

    /// Preferred lookup method (used by `BookSpec`).
    func size(for id: String) -> BlurbSize? {
        sizes.first { $0.id == id }
    }
}
