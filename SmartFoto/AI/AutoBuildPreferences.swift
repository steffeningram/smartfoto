import Foundation

/// The Auto Build layout settings a user chose for a book, saved in the
/// document so the next run starts from them. Decoding is tolerant: missing
/// keys and unknown values fall back to defaults, so older and newer
/// documents both open.
struct AutoBuildPreferences: Codable, Equatable {
    /// Photo counts per page the planner may use.
    var allowedPageSizes: [Int] = [1, 2, 3, 4]
    /// Interior pages to aim for; `nil` → suggested from the photo count.
    var targetPageCount: Int? = nil
    var duplicates: DuplicateSensitivity = .default
    var sortOrder: BookSortOrder = .date
    /// Standout photos get a page of their own.
    var heroPages: Bool = true
    /// The best photo goes on an empty front cover.
    var fillCover: Bool = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case allowedPageSizes, targetPageCount, duplicates, sortOrder, heroPages, fillCover
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AutoBuildPreferences()
        let sizes = (try? c.decodeIfPresent([Int].self, forKey: .allowedPageSizes)) ?? nil
        allowedPageSizes = sizes.map { $0.filter { $0 >= 1 } }.flatMap { $0.isEmpty ? nil : $0 }
            ?? defaults.allowedPageSizes
        targetPageCount = (try? c.decodeIfPresent(Int.self, forKey: .targetPageCount)) ?? nil
        duplicates = ((try? c.decodeIfPresent(String.self, forKey: .duplicates)) ?? nil)
            .flatMap(DuplicateSensitivity.init(rawValue:)) ?? defaults.duplicates
        sortOrder = ((try? c.decodeIfPresent(String.self, forKey: .sortOrder)) ?? nil)
            .flatMap(BookSortOrder.init(rawValue:)) ?? defaults.sortOrder
        heroPages = ((try? c.decodeIfPresent(Bool.self, forKey: .heroPages)) ?? nil) ?? defaults.heroPages
        fillCover = ((try? c.decodeIfPresent(Bool.self, forKey: .fillCover)) ?? nil) ?? defaults.fillCover
    }

    /// The planner options these settings describe.
    func options(base: AutoLayoutOptions = .default) -> AutoLayoutOptions {
        var o = base
        o.allowedPageSizes = allowedPageSizes.sorted()
        o.targetPageCount = targetPageCount
        o.duplicateDistanceThreshold = duplicates.threshold
        o.sortOrder = sortOrder
        o.heroPages = heroPages
        o.fillCover = fillCover
        return o
    }
}
