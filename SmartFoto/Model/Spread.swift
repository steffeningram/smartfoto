import Foundation

/// A two-page spread: a left page paired with a right page.
///
/// The cover spread is special — its left page is the back cover and its
/// right page is the front cover (in left-to-right reading order).
struct Spread: Codable, Identifiable {

    // MARK: - Properties

    let id: UUID
    /// `true` only for the first spread, which represents the book cover.
    var isCover: Bool
    /// The left-hand page of the spread.
    var leftPage: Page
    /// The right-hand page of the spread.
    var rightPage: Page

    // MARK: - Initialiser

    init(id: UUID = UUID(),
         isCover: Bool = false,
         leftPage: Page = .makeBlank(),
         rightPage: Page = .makeBlank()) {
        self.id = id
        self.isCover = isCover
        self.leftPage = leftPage
        self.rightPage = rightPage
    }

    // MARK: - Factory

    /// Returns a blank cover spread.
    static func makeCover() -> Spread {
        Spread(isCover: true,
               leftPage: .makeBlank(),
               rightPage: .makeBlank())
    }

    /// Returns a blank content spread.
    static func makeBlank() -> Spread {
        Spread(isCover: false,
               leftPage: .makeBlank(),
               rightPage: .makeBlank())
    }
}
