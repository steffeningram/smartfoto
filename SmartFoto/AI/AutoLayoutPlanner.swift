import Foundation
import CoreGraphics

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

    /// Builds a page for the given photos on a page of `pageAspect`
    /// (pageWidth/pageHeight). Counts 1–4 use orientation-aware curated templates;
    /// counts 5–16 use the procedural justified-rows engine. Photos are assigned
    /// best-score→largest-slot (hero) then by aspect fit, and each gets a
    /// smart-crop transform from its focal point.
    static func makePage(from photos: [ScoredAsset], pageAspect: Double) -> Page {
        guard !photos.isEmpty else { return Page.makeBlank() }
        let ranked = photos.sorted { $0.score > $1.score }
        let n = ranked.count

        // 1. Slot rects + template id.
        let slotRects: [CGRect]
        let templateID: String
        if n <= 4 {
            let orientations = ranked.map { PhotoOrientation.classify(aspect: $0.imageAspect) }
            let tmpl = LayoutTemplate.template(forPhotoCount: n, orientations: orientations, pageAspect: pageAspect)
            slotRects = tmpl.frameRects.map { $0.cgRect }
            templateID = tmpl.id
        } else if n <= 16 {
            slotRects = JustifiedRowsLayout.slots(aspects: ranked.map { $0.imageAspect }, pageAspect: pageAspect)
            templateID = "procedural.justified.\(n)"
        } else {
            return makePage(from: Array(ranked.prefix(16)), pageAspect: pageAspect)
        }

        // 2. Assign photos to slots: best photo → largest slot; remaining slots
        //    (area-desc) take the best aspect-fit remaining photo.
        let slotOrder = slotRects.indices.sorted {
            (slotRects[$0].width * slotRects[$0].height) > (slotRects[$1].width * slotRects[$1].height)
        }
        var remainingPhotos = Array(ranked.indices)
        var assignment = [Int: Int]()
        if let firstSlot = slotOrder.first, !remainingPhotos.isEmpty {
            assignment[firstSlot] = remainingPhotos.removeFirst()
        }
        for slot in slotOrder.dropFirst() {
            guard !remainingPhotos.isEmpty else { break }
            let slotA = PhotoOrientation.slotAspect(slotRects[slot], pageAspect: pageAspect)
            let pick = remainingPhotos.min {
                abs(ranked[$0].imageAspect - slotA) < abs(ranked[$1].imageAspect - slotA)
            }!
            assignment[slot] = pick
            remainingPhotos.removeAll { $0 == pick }
        }

        // 3. Build the page (procedural pages carry their rects; see Page.customFrameRects).
        var page: Page
        if templateID.hasPrefix("procedural.") {
            page = Page(templateID: templateID,
                        frames: slotRects.indices.map { PhotoFrame(slotIndex: $0) },
                        customFrameRects: slotRects.map { CodableCGRect($0) })
        } else {
            page = Page.makeBlank(templateID: templateID)
        }
        for slot in slotRects.indices {
            guard let pIdx = assignment[slot] else { continue }
            let photo = ranked[pIdx]
            let slotA = PhotoOrientation.slotAspect(slotRects[slot], pageAspect: pageAspect)
            let t = SmartCrop.transform(focalPoint: photo.focalPoint,
                                        imageAspect: photo.imageAspect, slotAspect: slotA)
            if let fi = page.frames.firstIndex(where: { $0.slotIndex == slot }) {
                page.frames[fi].assetID = photo.assetID
                page.frames[fi].transform = t
            }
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
        options: AutoLayoutOptions,
        pageAspect: Double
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
                pages.append(makePage(from: chunk, pageAspect: pageAspect))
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
