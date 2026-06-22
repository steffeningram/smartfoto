import Foundation

/// Pure layout planning: turns chronological scenes of scored photos into a
/// sequence of `Spread`s using the existing count-matched `LayoutTemplate`
/// library. No Vision/AppKit — fully unit-testable.
enum AutoLayoutPlanner {

    /// Splits `photoCount` photos into pages of at most `maxPerPage`, balanced
    /// so page sizes differ by at most one (e.g. 7/4 → [4, 3], 10/4 → [4, 3, 3]).
    static func packPages(photoCount: Int, maxPerPage: Int) -> [Int] {
        guard photoCount > 0 else { return [] }
        let perPage = max(1, maxPerPage)
        let pageCount = (photoCount + perPage - 1) / perPage
        let base = photoCount / pageCount
        let remainder = photoCount % pageCount
        // First `remainder` pages get one extra so larger pages come first.
        return (0..<pageCount).map { $0 < remainder ? base + 1 : base }
    }

    /// Builds a single `Page` for the given photos: picks the count-matched
    /// template, then assigns photos to frame slots **best-score first** so the
    /// strongest shot occupies slot 0 (the hero/feature slot in every built-in
    /// template). Newly placed photos get the aspect-fill `.identity` transform.
    static func makePage(from photos: [ScoredAsset]) -> Page {
        guard !photos.isEmpty else { return Page.makeBlank() }
        let template = LayoutTemplate.template(forPhotoCount: photos.count)
        var page = Page.makeBlank(templateID: template.id)
        let ranked = photos.sorted { $0.score > $1.score }
        for (slot, photo) in ranked.enumerated() {
            guard let idx = page.frames.firstIndex(where: { $0.slotIndex == slot }) else { break }
            page.frames[idx].assetID = photo.assetID
            page.frames[idx].transform = .identity
        }
        return page
    }
}
