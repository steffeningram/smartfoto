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
    /// How alike photos must be to leave one out (see `SimilarPhotos`); 0 keeps all.
    var similarPhotos: Float = SimilarPhotos.default
    var sortOrder: BookSortOrder = .date
    /// Standout photos get a page of their own.
    var heroPages: Bool = true
    /// The best photo goes on an empty front cover.
    var fillCover: Bool = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case allowedPageSizes, targetPageCount, similarPhotos, sortOrder, heroPages, fillCover
        /// Named level saved by older builds; read for migration only.
        case duplicates
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(allowedPageSizes, forKey: .allowedPageSizes)
        try c.encodeIfPresent(targetPageCount, forKey: .targetPageCount)
        try c.encode(similarPhotos, forKey: .similarPhotos)
        try c.encode(sortOrder, forKey: .sortOrder)
        try c.encode(heroPages, forKey: .heroPages)
        try c.encode(fillCover, forKey: .fillCover)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AutoBuildPreferences()
        let sizes = (try? c.decodeIfPresent([Int].self, forKey: .allowedPageSizes)) ?? nil
        allowedPageSizes = sizes.map { $0.filter { $0 >= 1 } }.flatMap { $0.isEmpty ? nil : $0 }
            ?? defaults.allowedPageSizes
        targetPageCount = (try? c.decodeIfPresent(Int.self, forKey: .targetPageCount)) ?? nil
        let saved = ((try? c.decodeIfPresent(Float.self, forKey: .similarPhotos)) ?? nil)
            .flatMap { $0 == 0 || SimilarPhotos.range.contains($0) ? $0 : nil }
        let legacy = ((try? c.decodeIfPresent(String.self, forKey: .duplicates)) ?? nil)
            .flatMap(SimilarPhotos.legacyThreshold)
        similarPhotos = saved ?? legacy ?? defaults.similarPhotos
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
        o.duplicateDistanceThreshold = similarPhotos
        o.sortOrder = sortOrder
        o.heroPages = heroPages
        o.fillCover = fillCover
        return o
    }
}
