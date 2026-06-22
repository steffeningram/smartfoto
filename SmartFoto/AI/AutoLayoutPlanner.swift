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

    /// Splits a scene's `photoCount` photos into VARIED page sizes (rather than
    /// uniform near-`maxPerPage` pages) so the generated book mixes layouts
    /// instead of repeating one grid. A substantial scene leads with a single
    /// full-page "hero" shot, then cycles a palette of page sizes. `seed` (the
    /// scene index) staggers the palette so successive scenes don't all start
    /// the same way. The returned sizes always sum to `photoCount`, so no photo
    /// is ever dropped.
    static func pageSizesForScene(photoCount: Int, maxPerPage: Int, seed: Int) -> [Int] {
        guard photoCount > 0 else { return [] }
        let cap = max(1, maxPerPage)
        var remaining = photoCount
        var pages: [Int] = []

        // Lead a substantial scene with a single hero page (the scene's best
        // photo, since photos are ranked before chunking).
        if photoCount >= 3 {
            pages.append(1)
            remaining -= 1
        }

        // Palette of page sizes, clamped to the cap, biased toward variety.
        let palette = [3, 2, 4, 2, 1, 3].map { min($0, cap) }
        var i = max(0, seed)
        while remaining > 0 {
            let size = min(palette[i % palette.count], remaining)
            pages.append(size)
            remaining -= size
            i += 1
        }
        return pages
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

    /// Generates the full spread list for a book: one or more interior spreads
    /// per scene (scenes never share a spread), with the existing `coverSpread`
    /// preserved at index 0. Pads with blank spreads up to
    /// `options.minInteriorSpreads` so the book still meets Blurb's page minimum.
    static func plan(
        scenes: [[ScoredAsset]],
        coverSpread: Spread,
        options: AutoLayoutOptions
    ) -> [Spread] {
        var interior: [Spread] = []

        for (sceneIndex, scene) in scenes.enumerated() where !scene.isEmpty {
            let ranked = scene.sorted { $0.score > $1.score }
            let pageSizes = pageSizesForScene(photoCount: ranked.count,
                                              maxPerPage: options.maxPhotosPerPage,
                                              seed: sceneIndex)

            // Slice the ranked scene into per-page chunks.
            var cursor = 0
            var pages: [Page] = []
            for size in pageSizes {
                let chunk = Array(ranked[cursor..<(cursor + size)])
                pages.append(makePage(from: chunk))
                cursor += size
            }

            // Pair pages into spreads (left, right); odd final page → blank right.
            var i = 0
            while i < pages.count {
                let left = pages[i]
                let right = (i + 1 < pages.count) ? pages[i + 1] : Page.makeBlank()
                interior.append(Spread(isCover: false, leftPage: left, rightPage: right))
                i += 2
            }
        }

        while interior.count < options.minInteriorSpreads {
            interior.append(Spread.makeBlank())
        }

        return [coverSpread] + interior
    }
}
