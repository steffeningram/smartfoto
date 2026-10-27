import Foundation

/// The root model for a SmartFoto photo-book document.
///
/// `BookProject` is persisted as `book.json` inside the `.smartfoto` package.
/// All child types are `Codable`; no UIKit or AppKit is imported here.
struct BookProject: Codable, Identifiable {

    // MARK: - Properties

    let id: UUID
    var title: String
    var spec: BookSpec
    var spreads: [Spread]
    /// Photo assets that have been imported into this project.
    var assets: [Asset]
    /// Monotonically increasing schema version for future migrations.
    var schemaVersion: Int
    /// The Auto Build settings last used for this book; `nil` until the
    /// first Auto Build (and in documents saved before this existed).
    var autoBuildSettings: AutoBuildPreferences? = nil
    /// White space around and between photos on every page; `nil` (older
    /// books) means `.normal`.
    var pageSpacing: PageSpacing? = nil

    /// The book's page spacing.
    var spacing: PageSpacing { pageSpacing ?? .normal }

    // MARK: - Initialiser

    init(id: UUID = UUID(),
         title: String = "Untitled Book",
         spec: BookSpec = BookSpec(),
         spreads: [Spread] = [],
         assets: [Asset] = [],
         schemaVersion: Int = 1) {
        self.id = id
        self.title = title
        self.spec = spec
        self.spreads = spreads
        self.assets = assets
        self.schemaVersion = schemaVersion
    }

    // MARK: - Factory

    /// Creates a new `BookProject` seeded with the minimum required spreads.
    ///
    /// Blurb requires a minimum of 20 interior pages (not counting cover).
    /// Interior pages are arranged as spreads (pairs of 2), so we need 10
    /// interior spreads. The cover spread is separate and additional.
    static func new(spec: BookSpec) -> BookProject {
        // Cover spread
        let coverSpread = Spread.makeCover()

        // 10 blank interior spreads → 20 interior pages (Blurb minimum)
        let interiorSpreads = (0 ..< 10).map { _ in Spread.makeBlank() }

        return BookProject(
            title: "Untitled Book",
            spec: spec,
            spreads: [coverSpread] + interiorSpreads,
            assets: [],
            schemaVersion: 1
        )
    }
}
