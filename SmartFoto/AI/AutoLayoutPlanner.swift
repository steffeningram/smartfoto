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
    /// `avoiding` (usually the previous page's template) is passed on to the
    /// template choice so equally good layouts take turns.
    static func makePage(from photos: [ScoredAsset], pageAspect: Double,
                         avoiding avoidID: String? = nil, spacing: PageSpacing = .normal) -> Page {
        guard !photos.isEmpty else { return Page.makeBlank() }
        let ranked = photos.sorted { $0.score > $1.score }
        let n = ranked.count

        // 1. Slot rects + template id.
        let slotRects: [CGRect]
        let templateID: String
        if n <= 4 {
            let orientations = ranked.map { PhotoOrientation.classify(aspect: $0.imageAspect) }
            let tmpl = LayoutTemplate.template(forPhotoCount: n, orientations: orientations,
                                               pageAspect: pageAspect, avoiding: avoidID)
            slotRects = tmpl.frameRects.map { $0.cgRect }
            templateID = tmpl.id
        } else if n <= 16 {
            slotRects = JustifiedRowsLayout.slots(aspects: ranked.map { $0.imageAspect }, pageAspect: pageAspect)
            templateID = "procedural.justified.\(n)"
        } else {
            return makePage(from: Array(ranked.prefix(16)), pageAspect: pageAspect,
                            avoiding: avoidID, spacing: spacing)
        }

        // Slots as drawn with the book's spacing (stored rects stay at normal
        // spacing; see `PageSpacing`), so crops are computed for the real shape.
        let drawnRects = slotRects.map(spacing.respaced)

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
            let slotA = PhotoOrientation.slotAspect(drawnRects[slot], pageAspect: pageAspect)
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
            let slotA = PhotoOrientation.slotAspect(drawnRects[slot], pageAspect: pageAspect)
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

    // MARK: - Page budget

    /// The page counts `photoCount` photos can fill with `allowedSizes` photos
    /// per page: from all pages at the largest size to all at the smallest.
    /// `0...0` for no photos. Every count in the range is achievable because
    /// `sequence` may use an in-between size when the allowed ones can't add
    /// up exactly (as `distribute`'s remainder page always could).
    static func feasiblePageRange(photoCount: Int, allowedSizes: [Int]) -> ClosedRange<Int> {
        guard photoCount > 0 else { return 0...0 }
        let sizes = normalizedSizes(allowedSizes)
        let lower = (photoCount + sizes.last! - 1) / sizes.last!
        let upper = max(lower, photoCount / sizes.first!)
        return lower...upper
    }

    /// The page counts a whole book of these scenes can fill (each scene
    /// starts on a new page). `0...0` for no photos.
    static func feasiblePageRange(sceneSizes: [Int], allowedSizes: [Int]) -> ClosedRange<Int> {
        let ranges = sceneSizes.map { feasiblePageRange(photoCount: $0, allowedSizes: allowedSizes) }
        return ranges.reduce(0) { $0 + $1.lowerBound }...ranges.reduce(0) { $0 + $1.upperBound }
    }

    /// Splits a `target` page count across scenes in proportion to their photo
    /// counts (largest remainder, so the parts sum exactly), within each
    /// scene's feasible range. The target itself is clamped to what the scenes
    /// can fill. With `preferEven`, pairs of odd counts are nudged to even ones
    /// so most scenes start on a new spread.
    static func allocatePages(sceneSizes: [Int], target: Int, allowedSizes: [Int],
                              preferEven: Bool = true) -> [Int] {
        let ranges = sceneSizes.map { feasiblePageRange(photoCount: $0, allowedSizes: allowedSizes) }
        let total = sceneSizes.reduce(0, +)
        guard total > 0 else { return sceneSizes.map { _ in 0 } }
        let goal = min(max(target, ranges.reduce(0) { $0 + $1.lowerBound }),
                       ranges.reduce(0) { $0 + $1.upperBound })

        let shares = sceneSizes.map { Double(goal) * Double($0) / Double(total) }
        var pages = shares.indices.map { min(max(Int(shares[$0]), ranges[$0].lowerBound), ranges[$0].upperBound) }
        // Hand out (or take back) the difference, most-deserving scene first.
        var diff = goal - pages.reduce(0, +)
        while diff != 0 {
            let step = diff > 0 ? 1 : -1
            // Adding: the scene furthest below its share; removing: furthest above.
            func need(_ i: Int) -> Double { (shares[i] - Double(pages[i])) * Double(step) }
            let open = pages.indices.filter { ranges[$0].contains(pages[$0] + step) }
            guard let pick = open.max(by: { need($0) < need($1) }) else { break }
            pages[pick] += step
            diff -= step
        }

        if preferEven {
            // Move one page between two odd scenes, whichever way keeps both
            // closer to their share.
            var odd = pages.indices.filter { pages[$0] % 2 == 1 }
            while odd.count >= 2 {
                let a = odd.removeFirst(), b = odd.removeFirst()
                let moves = [(a, b), (b, a)].filter { up, down in
                    ranges[up].contains(pages[up] + 1) && ranges[down].contains(pages[down] - 1)
                }
                guard let (up, down) = moves.min(by: { m1, m2 in
                    func cost(_ m: (Int, Int)) -> Double {
                        abs(Double(pages[m.0] + 1) - shares[m.0]) + abs(Double(pages[m.1] - 1) - shares[m.1])
                    }
                    return cost(m1) < cost(m2)
                }) else { continue }
                pages[up] += 1
                pages[down] -= 1
            }
        }
        return pages
    }

    // MARK: - Scene layout

    /// Page sizes (in book order) for one scene filling `pageCount` pages.
    /// With `heroPages`, standout photos — clearly above the scene's typical
    /// score — each get a page of their own, as many as the budget allows; the
    /// photos between them get varied page sizes.
    static func sceneLayout(_ scene: [ScoredAsset], pageCount: Int, allowedSizes: [Int],
                            heroPages: Bool) -> [Int] {
        let n = scene.count
        guard n > 0 else { return [] }
        let sizes = normalizedSizes(allowedSizes)
        let pageCount = max(1, pageCount)

        var heroes: [Int] = []
        if heroPages, sizes.first == 1, sizes.count > 1, n >= 4, pageCount >= 2 {
            let sortedScores = scene.map(\.score).sorted()
            let median = sortedScores[sortedScores.count / 2]
            let maxHeroes = max(1, pageCount / 5)
            // Every hero page packs the other pages tighter; stop before they
            // get noticeably denser than the scene's natural density.
            let densityCap = Double(n) / Double(pageCount) * 1.15
            let standouts = scene.indices
                .filter { scene[$0].score >= median + 0.08 }
                .sorted { scene[$0].score > scene[$1].score }
            for candidate in standouts where heroes.count < maxHeroes {
                let trial = (heroes + [candidate]).sorted()
                let left = pageCount - trial.count
                guard left > 0, Double(n - trial.count) / Double(left) <= max(densityCap, 1) else { break }
                if segmentsFit(heroes: trial, photoCount: n, pageCount: pageCount, sizes: sizes) {
                    heroes = trial
                }
            }
        }

        // Runs of photos between heroes, and the pages each run gets.
        var runs: [Int] = []
        var start = 0
        for h in heroes { runs.append(h - start); start = h + 1 }
        runs.append(n - start)
        let runPages = allocatePages(sceneSizes: runs, target: pageCount - heroes.count,
                                     allowedSizes: sizes, preferEven: false)

        var result: [Int] = []
        for (i, run) in runs.enumerated() {
            result += sequence(photoCount: run, pageCount: runPages[i], sizes: sizes, after: result)
            if i < heroes.count { result.append(1) }
        }
        return result
    }

    /// Whether splitting the scene at `heroes` still fits `pageCount` pages.
    private static func segmentsFit(heroes: [Int], photoCount: Int, pageCount: Int, sizes: [Int]) -> Bool {
        var runs: [Int] = []
        var start = 0
        for h in heroes { runs.append(h - start); start = h + 1 }
        runs.append(photoCount - start)
        let ranges = runs.map { feasiblePageRange(photoCount: $0, allowedSizes: sizes) }
        let left = pageCount - heroes.count
        return ranges.reduce(0) { $0 + $1.lowerBound } <= left
            && ranges.reduce(0) { $0 + $1.upperBound } >= left
    }

    /// Varied page sizes for `photoCount` photos on exactly `pageCount` pages:
    /// each page takes the allowed size nearest the running ideal, avoiding a
    /// repeat of the last two sizes (and an unearned single-photo page) when
    /// another size still lets the rest fit exactly. When the allowed sizes
    /// can't add up exactly (e.g. 8 photos on one page with 6 and 9 allowed),
    /// as few pages as possible take an in-between size instead, so the page
    /// count always holds for counts within `feasiblePageRange`.
    static func sequence(photoCount: Int, pageCount: Int, sizes: [Int], after previous: [Int] = []) -> [Int] {
        guard photoCount > 0, pageCount > 0 else { return [] }
        let allowed = normalizedSizes(sizes)
        let anySize = Array(1...max(allowed.last!, (photoCount + pageCount - 1) / pageCount))

        // reachable[j][r]: r photos fill exactly j pages using `set`.
        func table(_ set: [Int]) -> [[Bool]] {
            var t = Array(repeating: Array(repeating: false, count: photoCount + 1), count: pageCount + 1)
            t[0][0] = true
            for j in 1...pageCount {
                for r in 1...photoCount { t[j][r] = set.contains { $0 <= r && t[j - 1][r - $0] } }
            }
            return t
        }
        let exact = table(allowed)
        let relaxed = table(anySize)

        var result: [Int] = []
        var history = previous
        var remaining = photoCount
        for pagesLeft in stride(from: pageCount, through: 1, by: -1) {
            let ideal = Double(remaining) / Double(pagesLeft)
            // Stay on allowed sizes while they can still finish the job.
            let useExact = exact[pagesLeft][remaining]
            let candidates = (useExact ? allowed : anySize).filter {
                $0 <= remaining && (useExact ? exact : relaxed)[pagesLeft - 1][remaining - $0]
            }
            func cost(_ size: Int) -> Double {
                var c = abs(Double(size) - ideal)
                if size == history.last { c += 1.25 }
                if history.count >= 2, size == history[history.count - 2] { c += 1.0 }
                if size == 1, allowed.count > 1 { c += 0.5 }
                if !allowed.contains(size) { c += 3 }
                return c
            }
            func lastUse(_ size: Int) -> Int { history.lastIndex(of: size) ?? -1 }
            guard let pick = candidates.min(by: {
                let c0 = cost($0), c1 = cost($1)
                if abs(c0 - c1) > 1e-9 { return c0 < c1 }
                if lastUse($0) != lastUse($1) { return lastUse($0) < lastUse($1) }
                return $0 > $1
            }) else {
                // Outside the feasible range: keep every photo (no-drop wins).
                return result + distribute(photoCount: remaining, pageCount: pagesLeft, allowedSizes: allowed)
            }
            result.append(pick)
            history.append(pick)
            remaining -= pick
        }
        return result
    }

    private static func normalizedSizes(_ allowed: [Int]) -> [Int] {
        let sizes = Array(Set(allowed.filter { $0 >= 1 })).sorted()
        return sizes.isEmpty ? [1] : sizes
    }

    // MARK: - Book

    /// Generates the full spread list for a book, with the existing
    /// `coverSpread` preserved at index 0.
    ///
    /// Each scene starts on a new page and pages then flow continuously, so a
    /// scene ending on a left page doesn't leave a blank page mid-book. With a
    /// target page count the budget is split across scenes exactly (clamped
    /// to what the photos can fill), preferring even counts so scenes usually
    /// start on a new spread. Pads with blank spreads up to
    /// `options.minInteriorSpreads` so the book still meets Blurb's page minimum.
    static func plan(
        scenes: [[ScoredAsset]],
        coverSpread: Spread,
        options: AutoLayoutOptions,
        pageAspect: Double
    ) -> [Spread] {
        let nonEmpty = scenes.filter { !$0.isEmpty }
        let budgets: [Int]? = options.targetPageCount.map {
            allocatePages(sceneSizes: nonEmpty.map(\.count), target: $0,
                          allowedSizes: options.allowedPageSizes)
        }

        var pages: [Page] = []
        for (sceneIndex, scene) in nonEmpty.enumerated() {
            // Chunk in the scene's given order — it already reflects the chosen
            // book order (chronological, by name, or by quality). Re-ranking by
            // score here would discard that order; `makePage` ranks only within
            // a page to pick which photo gets the largest slot.
            let pageSizes: [Int]
            if let budgets {
                pageSizes = sceneLayout(scene, pageCount: budgets[sceneIndex],
                                        allowedSizes: options.allowedPageSizes,
                                        heroPages: options.heroPages)
            } else {
                pageSizes = pageSizesForScene(photoCount: scene.count,
                                              maxPerPage: options.maxPhotosPerPage,
                                              seed: sceneIndex)
            }

            var cursor = 0
            for size in pageSizes {
                let end = min(cursor + size, scene.count)
                let chunk = Array(scene[cursor..<end])
                if !chunk.isEmpty {
                    pages.append(makePage(from: chunk, pageAspect: pageAspect,
                                          avoiding: pages.last?.templateID,
                                          spacing: options.pageSpacing))
                }
                cursor = end
            }
        }

        // Pair pages into spreads (left, right); an odd final page → blank right.
        var interior: [Spread] = []
        var i = 0
        while i < pages.count {
            let right = (i + 1 < pages.count) ? pages[i + 1] : Page.makeBlank()
            interior.append(Spread(isCover: false, leftPage: pages[i], rightPage: right))
            i += 2
        }
        while interior.count < options.minInteriorSpreads {
            interior.append(Spread.makeBlank())
        }

        var cover = coverSpread
        if options.fillCover, cover.rightPage.photoCount == 0,
           let best = coverPhoto(from: nonEmpty.flatMap { $0 }, pageAspect: pageAspect) {
            // Front cover = the cover spread's right page. Keep its identity and
            // background; take the planned single-photo layout and crop.
            let planned = makePage(from: [best], pageAspect: pageAspect, spacing: options.pageSpacing)
            cover.rightPage.templateID = planned.templateID
            cover.rightPage.frames = planned.frames
            cover.rightPage.customFrameRects = planned.customFrameRects
        }

        return [cover] + interior
    }

    /// The photo for the front cover: the best score, with a photo whose
    /// orientation suits the cover preferred unless another is clearly better.
    static func coverPhoto(from photos: [ScoredAsset], pageAspect: Double) -> ScoredAsset? {
        let coverShape = PhotoOrientation.classify(aspect: pageAspect)
        func value(_ p: ScoredAsset) -> Double {
            p.score - (PhotoOrientation.classify(aspect: p.imageAspect) == coverShape ? 0 : 0.1)
        }
        return photos.max { value($0) < value($1) }
    }
}
