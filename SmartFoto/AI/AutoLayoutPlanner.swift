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

        // Lead a substantial scene with a single hero page (the scene's first
        // photo in book order).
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

    /// Splits `photoCount` photos into page sizes drawn from `allowedSizes`,
    /// aiming for ~`pageCount` pages. Sizes ALWAYS sum to `photoCount` (no
    /// photo dropped); page count is a goal but the no-drop invariant wins.
    /// If a trailing remainder is smaller than the smallest allowed size (only
    /// possible when 1 is not allowed), it becomes its own final page.
    static func distribute(photoCount: Int, pageCount: Int, allowedSizes: [Int]) -> [Int] {
        guard photoCount > 0 else { return [] }
        let sizes = Array(Set(allowedSizes.filter { $0 >= 1 })).sorted()
        guard !sizes.isEmpty else { return Array(repeating: 1, count: photoCount) }

        var result: [Int] = []
        var remaining = photoCount
        var pagesLeft = max(1, pageCount)
        while remaining > 0 {
            let ideal = max(1, (remaining + pagesLeft - 1) / pagesLeft)
            // Pick the largest allowed size that is <= ideal; fall back to smallest.
            let chosen: Int
            if let c = sizes.last(where: { $0 <= ideal }) {
                // If remaining < c we might overshoot; clamp to remaining only when
                // the smallest size also exceeds remaining (remainder case).
                chosen = min(c, remaining)
            } else {
                // No allowed size fits ideal — use smallest (remainder becomes its own page).
                chosen = min(sizes[0], remaining)
            }
            result.append(chosen)
            remaining -= chosen
            pagesLeft = max(1, pagesLeft - 1)
        }
        return result
    }

    /// Returns a reasonable target page count for `photoCount` photos given
    /// `allowedSizes` (used to seed the settings slider). Uses the average
    /// allowed size, floored so short albums still meet a sensible minimum.
    static func suggestedPageCount(photoCount: Int, allowedSizes: [Int]) -> Int {
        guard photoCount > 0 else { return 1 }
        let sizes = allowedSizes.filter { $0 >= 1 }
        let avg = sizes.isEmpty ? 1.0 : Double(sizes.reduce(0, +)) / Double(sizes.count)
        let byAverage = Int((Double(photoCount) / max(1.0, avg)).rounded(.up))
        return max(10, byAverage)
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

        let nonEmpty = scenes.filter { !$0.isEmpty }
        let totalPhotos = nonEmpty.reduce(0) { $0 + $1.count }

        for (sceneIndex, scene) in nonEmpty.enumerated() {
            // Chunk in the scene's given order — it already reflects the chosen
            // book order (chronological, by name, or by quality). Re-ranking by
            // score here would discard that order; `makePage` ranks only within
            // a page to pick which photo gets the largest slot.
            let ordered = scene

            let pageSizes: [Int]
            if let target = options.targetPageCount, totalPhotos > 0 {
                // Allocate this scene a share of the target proportional to its size.
                let share = Double(target) * Double(ordered.count) / Double(totalPhotos)
                let scenePages = max(1, Int(share.rounded()))
                pageSizes = distribute(photoCount: ordered.count,
                                       pageCount: scenePages,
                                       allowedSizes: options.allowedPageSizes)
            } else {
                pageSizes = pageSizesForScene(photoCount: ordered.count,
                                              maxPerPage: options.maxPhotosPerPage,
                                              seed: sceneIndex)
            }

            // Slice the scene, in book order, into per-page chunks.
            var cursor = 0
            var pages: [Page] = []
            for size in pageSizes {
                let end = min(cursor + size, ordered.count)
                let chunk = Array(ordered[cursor..<end])
                if !chunk.isEmpty { pages.append(makePage(from: chunk, pageAspect: pageAspect)) }
                cursor = end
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
