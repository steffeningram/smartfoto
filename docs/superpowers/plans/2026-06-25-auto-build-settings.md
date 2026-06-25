# Auto Build Settings & Single-Pass Analysis Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a pre-build Auto Build settings sheet (page sizes, target page count, live duplicate sensitivity, sort order) and fix the misleading "second analysis" messaging, without re-running Vision.

**Architecture:** Extend the pure `AutoLayoutOptions`/`AutoLayoutPlanner`/`DuplicateGrouper` core with new tunables and a page-count-driven distribution algorithm; apply sort order in `AutoBuildService` before grouping; add a SwiftUI settings sheet that previews kept-photo count live from persisted feature prints; wire `ProjectWindow` to present it and pass the chosen options.

**Tech Stack:** Swift 5.9, SwiftUI, macOS 14+, XCTest. On-device only (Apple Vision data already persisted at import; no network).

## Global Constraints

- Build (authoritative, no Xcode UI): `swiftc -sdk $(xcrun --sdk macosx --show-sdk-path) -target arm64-apple-macos14.0 $(find SmartFoto -name '*.swift') -o /tmp/smartfoto-build-check` — exit 0.
- After adding ANY new `.swift` file (impl or test), run `xcodegen generate` BEFORE `xcodebuild test`.
- Tests: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS'` — expect `** TEST SUCCEEDED **`. Re-run on flaky `Code=4097` / simulator-connection errors (not real failures).
- SourceKit cross-file diagnostics ("Cannot find type X", "No such module XCTest") are FALSE POSITIVES here; only whole-module swiftc / xcodebuild results matter.
- The pipeline must NEVER re-run Vision on already-analyzed assets — it consumes persisted `qualityScore`/`featurePrint`/`focalPoint`, falling back to `analyzer.analyze` only for assets missing them.
- Invariant: no imported photo is ever silently dropped — every kept photo is placed, every excluded one is listed as dropped. Page sizes always sum to the scene's photo count.
- Implementation by newest Sonnet (subagent per task); planning/review/verification by Opus.
- Git: branch is `feature/auto-build-settings`. Commit per task. Commit messages end with `Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>`.

---

## File Structure

- `SmartFoto/AI/PhotoMetrics.swift` — `AutoLayoutOptions` gains `allowedPageSizes`, `targetPageCount`, `sortOrder`; `maxPhotosPerPage` becomes computed. New `BookSortOrder` enum. `ScoredAsset` gains `name`.
- `SmartFoto/AI/AutoLayoutPlanner.swift` — new `distribute(...)` + `suggestedPageCount(...)`; `plan(...)` allocates a book-level page budget when `targetPageCount != nil`.
- `SmartFoto/AI/DuplicateGrouper.swift` — new `keptCount(...)` helper for the live preview.
- `SmartFoto/AI/AutoBuildService.swift` — new pure `makeScenes(...)`; applies sort order; invariant comment.
- `SmartFoto/Views/AutoBuildSettingsView.swift` — NEW settings sheet.
- `SmartFoto/Views/ProjectWindow.swift` — present settings sheet, pass options, relabel overlay.
- Tests: `AutoLayoutPlannerTests.swift` (extend), `AutoBuildOptionsTests.swift` (new), `DuplicateGrouperTests.swift` (extend or new), `AutoBuildScenesTests.swift` (new).

---

## Task 1: Extend `AutoLayoutOptions` + `BookSortOrder` + `ScoredAsset.name`

**Files:**
- Modify: `SmartFoto/AI/PhotoMetrics.swift`
- Modify: `SmartFotoTests/AutoLayoutPlannerTests.swift:80,94` (replace `opts.maxPhotosPerPage = 4`)
- Test: `SmartFotoTests/AutoBuildOptionsTests.swift` (new)

**Interfaces:**
- Produces:
  - `enum BookSortOrder: String, CaseIterable, Equatable { case date, name, quality }`
  - `AutoLayoutOptions.allowedPageSizes: [Int]` (default `[1, 2, 3, 4]`)
  - `AutoLayoutOptions.targetPageCount: Int?` (default `nil`)
  - `AutoLayoutOptions.sortOrder: BookSortOrder` (default `.date`)
  - `AutoLayoutOptions.maxPhotosPerPage: Int` — computed `{ allowedPageSizes.max() ?? 1 }`
  - `ScoredAsset.name: String` (default `""`)

- [ ] **Step 1: Write the failing test**

Create `SmartFotoTests/AutoBuildOptionsTests.swift`:

```swift
import XCTest
@testable import SmartFoto

final class AutoBuildOptionsTests: XCTestCase {
    func testDefaults() {
        let o = AutoLayoutOptions.default
        XCTAssertEqual(o.allowedPageSizes, [1, 2, 3, 4])
        XCTAssertNil(o.targetPageCount)
        XCTAssertEqual(o.sortOrder, .date)
    }

    func testMaxPhotosPerPageIsMaxOfAllowed() {
        var o = AutoLayoutOptions.default
        o.allowedPageSizes = [1, 4, 9, 16]
        XCTAssertEqual(o.maxPhotosPerPage, 16)
        o.allowedPageSizes = []
        XCTAssertEqual(o.maxPhotosPerPage, 1) // never zero
    }

    func testSortOrderCases() {
        XCTAssertEqual(BookSortOrder.allCases.count, 3)
    }

    func testScoredAssetNameDefaultsEmpty() {
        let s = ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.5)
        XCTAssertEqual(s.name, "")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' -only-testing:SmartFotoTests/AutoBuildOptionsTests`
Expected: FAIL ("Cannot find 'BookSortOrder'", "Value of type 'AutoLayoutOptions' has no member 'allowedPageSizes'").

- [ ] **Step 3: Implement**

In `SmartFoto/AI/PhotoMetrics.swift`, add `name` to `ScoredAsset`:

```swift
struct ScoredAsset: Equatable {
    let assetID: UUID
    let captureDate: Date?
    /// Composite 0…1 quality score from `PhotoScoring.composite`.
    let score: Double
    /// Source image aspect ratio (width / height); 1.0 if unknown.
    var imageAspect: Double = 1.0
    /// Subject focal point (normalized 0–1, top-left origin) for smart cropping.
    var focalPoint: CGPoint?
    /// Original file name, used when sorting the book by name.
    var name: String = ""

    init(assetID: UUID, captureDate: Date?, score: Double,
         imageAspect: Double = 1.0, focalPoint: CGPoint? = nil, name: String = "") {
        self.assetID = assetID
        self.captureDate = captureDate
        self.score = score
        self.imageAspect = imageAspect
        self.focalPoint = focalPoint
        self.name = name
    }
}
```

Replace the `AutoLayoutOptions` struct with:

```swift
/// How the book's photos are ordered (and whether date-scene grouping applies).
enum BookSortOrder: String, CaseIterable, Equatable {
    case date    // chronological scene grouping (capture date)
    case name    // flat order by original file name
    case quality // flat order by descending quality score
}

/// Tunables for the auto-build pipeline.
struct AutoLayoutOptions: Equatable {
    /// Allowed photo counts per page; the planner mixes sizes from this set.
    /// Sorted/deduped non-empty in practice; default mirrors the prior 1–4 behavior.
    var allowedPageSizes: [Int] = [1, 2, 3, 4]
    /// Desired total interior page count; the planner adapts density to approximate
    /// it (page count is the goal). `nil` keeps the legacy varied-per-scene behavior.
    var targetPageCount: Int? = nil
    /// Overall book ordering.
    var sortOrder: BookSortOrder = .date
    /// Minimum interior spreads to keep (Blurb requires ≥20 interior pages).
    var minInteriorSpreads: Int = 10
    /// Photos scoring below this are dropped as low quality.
    var minQualityScore: Double = 0.25
    /// Capture-date gap (seconds) above which a new scene starts.
    var sceneGapSeconds: TimeInterval = 30 * 60
    /// Feature-print distance below which two photos are treated as duplicates.
    /// Calibrated for the Euclidean (L2) distance between Vision's L2-normalized
    /// image feature prints; revisit if the feature-print format changes.
    var duplicateDistanceThreshold: Float = 0.35

    /// Largest allowed page size; never below 1. Derived from `allowedPageSizes`.
    var maxPhotosPerPage: Int { allowedPageSizes.max() ?? 1 }

    static let `default` = AutoLayoutOptions()
}
```

In `SmartFotoTests/AutoLayoutPlannerTests.swift`, replace both `opts.maxPhotosPerPage = 4` lines (around 80 and 94) with:

```swift
        opts.allowedPageSizes = [1, 2, 3, 4]
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' -only-testing:SmartFotoTests/AutoBuildOptionsTests`
Expected: PASS. Also confirm the whole-module build: `swiftc -sdk $(xcrun --sdk macosx --show-sdk-path) -target arm64-apple-macos14.0 $(find SmartFoto -name '*.swift') -o /tmp/smartfoto-build-check` exit 0.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/PhotoMetrics.swift SmartFotoTests/AutoBuildOptionsTests.swift SmartFotoTests/AutoLayoutPlannerTests.swift
git commit -m "feat(ai): add allowedPageSizes, targetPageCount, sortOrder to AutoLayoutOptions"
```

---

## Task 2: Page-size distribution + suggested page count

**Files:**
- Modify: `SmartFoto/AI/AutoLayoutPlanner.swift`
- Test: `SmartFotoTests/AutoLayoutPlannerTests.swift` (append)

**Interfaces:**
- Consumes: nothing new.
- Produces:
  - `AutoLayoutPlanner.distribute(photoCount: Int, pageCount: Int, allowedSizes: [Int]) -> [Int]` — page sizes summing exactly to `photoCount`, drawn from `allowedSizes`, count ≈ `pageCount`. A trailing remainder smaller than the smallest allowed size becomes its own final page (only possible when `1` is not allowed) so no photo is dropped.
  - `AutoLayoutPlanner.suggestedPageCount(photoCount: Int, allowedSizes: [Int]) -> Int` — a reasonable default target (used to seed the sheet slider).

- [ ] **Step 1: Write the failing test**

Append to `SmartFotoTests/AutoLayoutPlannerTests.swift`:

```swift
    // MARK: - distribute

    func testDistributeSumsToPhotoCount() {
        for n in 1...40 {
            let sizes = AutoLayoutPlanner.distribute(photoCount: n, pageCount: 5, allowedSizes: [1, 2, 3, 4])
            XCTAssertEqual(sizes.reduce(0, +), n, "sizes must sum to \(n)")
            XCTAssertTrue(sizes.allSatisfy { $0 >= 1 }, "no empty pages")
        }
    }

    func testDistributeUsesOnlyAllowedSizesWhenOneIsAllowed() {
        let sizes = AutoLayoutPlanner.distribute(photoCount: 17, pageCount: 4, allowedSizes: [1, 4, 9, 16])
        XCTAssertEqual(sizes.reduce(0, +), 17)
        XCTAssertTrue(sizes.allSatisfy { [1, 4, 9, 16].contains($0) }, "got \(sizes)")
    }

    func testDistributeApproachesTargetPageCount() {
        // 24 photos, target 6 pages, sizes 1–4 → 6 pages of 4.
        let sizes = AutoLayoutPlanner.distribute(photoCount: 24, pageCount: 6, allowedSizes: [1, 2, 3, 4])
        XCTAssertEqual(sizes.count, 6)
        XCTAssertEqual(sizes.reduce(0, +), 24)
    }

    func testDistributePageCountIsGoalNotDropping() {
        // Many photos but only size 1 allowed → can't honor a tiny target without
        // dropping; page count must grow to keep every photo (page count is goal,
        // but no-drop is the hard invariant).
        let sizes = AutoLayoutPlanner.distribute(photoCount: 30, pageCount: 5, allowedSizes: [1])
        XCTAssertEqual(sizes, Array(repeating: 1, count: 30))
    }

    func testDistributeRemainderFallbackWhenOneNotAllowed() {
        // Only 4-up allowed, 10 photos → [4,4,2]; the trailing 2 keeps all photos.
        let sizes = AutoLayoutPlanner.distribute(photoCount: 10, pageCount: 3, allowedSizes: [4])
        XCTAssertEqual(sizes.reduce(0, +), 10)
        XCTAssertEqual(sizes.filter { $0 == 4 }.count, 2)
    }

    func testSuggestedPageCountReasonable() {
        let p = AutoLayoutPlanner.suggestedPageCount(photoCount: 40, allowedSizes: [1, 2, 3, 4])
        XCTAssertGreaterThanOrEqual(p, 10)   // ≥ Blurb floor area
        XCTAssertLessThanOrEqual(p, 40)
    }
}
```

(Note: the closing `}` above replaces the file's final brace — append the methods before it instead if the file already ends with `}`.)

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' -only-testing:SmartFotoTests/AutoLayoutPlannerTests`
Expected: FAIL ("Type 'AutoLayoutPlanner' has no member 'distribute'").

- [ ] **Step 3: Implement**

Add to `enum AutoLayoutPlanner` in `SmartFoto/AI/AutoLayoutPlanner.swift` (after `pageSizesForScene`):

```swift
    /// Splits `photoCount` photos into page sizes drawn from `allowedSizes`,
    /// aiming for ~`pageCount` pages. The sizes ALWAYS sum to `photoCount` (no
    /// photo dropped); page count is the goal but yields to that invariant. If a
    /// trailing remainder is smaller than the smallest allowed size (only possible
    /// when 1 is not allowed), it becomes its own final page.
    static func distribute(photoCount: Int, pageCount: Int, allowedSizes: [Int]) -> [Int] {
        guard photoCount > 0 else { return [] }
        let sizes = Array(Set(allowedSizes.filter { $0 >= 1 })).sorted()
        guard !sizes.isEmpty else { return Array(repeating: 1, count: photoCount) }

        var result: [Int] = []
        var remaining = photoCount
        var pagesLeft = max(1, pageCount)
        while remaining > 0 {
            let ideal = max(1, Int((Double(remaining) / Double(max(1, pagesLeft))).rounded()))
            let feasible = sizes.filter { $0 <= remaining }
            let chosen: Int
            if feasible.isEmpty {
                // Remaining smaller than the smallest allowed size → final page.
                chosen = remaining
            } else {
                // Allowed size closest to the ideal; ties prefer the larger size.
                chosen = feasible.min { a, b in
                    let da = abs(a - ideal), db = abs(b - ideal)
                    return da != db ? da < db : a > b
                }!
            }
            result.append(chosen)
            remaining -= chosen
            pagesLeft = max(1, pagesLeft - 1)
        }
        return result
    }

    /// A reasonable default target page count for `photoCount` photos given the
    /// `allowedSizes` (used to seed the settings slider). Uses the average allowed
    /// size, floored so short albums still meet a sensible minimum.
    static func suggestedPageCount(photoCount: Int, allowedSizes: [Int]) -> Int {
        guard photoCount > 0 else { return 1 }
        let sizes = allowedSizes.filter { $0 >= 1 }
        let avg = sizes.isEmpty ? 1.0 : Double(sizes.reduce(0, +)) / Double(sizes.count)
        let byAverage = Int((Double(photoCount) / max(1.0, avg)).rounded(.up))
        return max(10, byAverage)
    }
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' -only-testing:SmartFotoTests/AutoLayoutPlannerTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/AutoLayoutPlanner.swift SmartFotoTests/AutoLayoutPlannerTests.swift
git commit -m "feat(ai): page-size distribution honoring allowed sizes and target page count"
```

---

## Task 3: Book-level page budget in `plan(...)`

**Files:**
- Modify: `SmartFoto/AI/AutoLayoutPlanner.swift:125-164` (the `plan` function)
- Test: `SmartFotoTests/AutoLayoutPlannerTests.swift` (append)

**Interfaces:**
- Consumes: `distribute(photoCount:pageCount:allowedSizes:)`, `pageSizesForScene(photoCount:maxPerPage:seed:)`, `AutoLayoutOptions.{allowedPageSizes,targetPageCount,maxPhotosPerPage,minInteriorSpreads}`.
- Produces: unchanged `plan(scenes:coverSpread:options:pageAspect:) -> [Spread]` signature; behavior now honors `targetPageCount`.

- [ ] **Step 1: Write the failing test**

Append to `SmartFotoTests/AutoLayoutPlannerTests.swift` (before the final brace):

```swift
    func testPlanHonorsTargetPageCountAcrossScenes() {
        func scene(_ n: Int, day: Int) -> [ScoredAsset] {
            (0..<n).map { i in
                ScoredAsset(assetID: UUID(),
                            captureDate: Date(timeIntervalSince1970: TimeInterval(day * 86_400 + i)),
                            score: 0.8)
            }
        }
        var opts = AutoLayoutOptions.default
        opts.allowedPageSizes = [1, 2, 3, 4]
        // 40 photos at avg 2.5/page → 16 pages is exactly feasible (each scene of
        // 20 → 8 pages). Target must be reachable without dropping photos, since
        // no-drop dominates the page-count goal (40 photos / max size 4 needs ≥10
        // pages, so a target below 10 could never be honored).
        opts.targetPageCount = 16
        opts.minInteriorSpreads = 1
        let scenes = [scene(20, day: 0), scene(20, day: 1)] // 40 photos
        let spreads = AutoLayoutPlanner.plan(scenes: scenes, coverSpread: .makeCover(),
                                             options: opts, pageAspect: 0.8)
        // Count interior pages that actually hold photos.
        let photoPages = spreads.filter { !$0.isCover }.flatMap { [$0.leftPage, $0.rightPage] }
            .filter { $0.frames.contains { $0.assetID != nil } }
        XCTAssertEqual(photoPages.count, 16, "feasible target page count should be honored")
        // Every photo placed (no drops).
        let placed = photoPages.flatMap { $0.frames.compactMap { $0.assetID } }.count
        XCTAssertEqual(placed, 40)
    }

    func testPlanNilTargetKeepsLegacyVariedBehavior() {
        let scene = (0..<12).map { i in
            ScoredAsset(assetID: UUID(),
                        captureDate: Date(timeIntervalSince1970: TimeInterval(i)), score: 0.7)
        }
        var opts = AutoLayoutOptions.default
        opts.targetPageCount = nil
        opts.minInteriorSpreads = 1
        let spreads = AutoLayoutPlanner.plan(scenes: [scene], coverSpread: .makeCover(),
                                             options: opts, pageAspect: 0.8)
        let placed = spreads.filter { !$0.isCover }
            .flatMap { [$0.leftPage, $0.rightPage] }
            .flatMap { $0.frames.compactMap { $0.assetID } }.count
        XCTAssertEqual(placed, 12)
    }
```

- [ ] **Step 2: Run test to verify it fails**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' -only-testing:SmartFotoTests/AutoLayoutPlannerTests/testPlanHonorsTargetPageCountAcrossScenes`
Expected: FAIL (page count not honored — currently uses `pageSizesForScene` only).

- [ ] **Step 3: Implement**

Replace the `plan` function body in `SmartFoto/AI/AutoLayoutPlanner.swift` with:

```swift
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
            let ranked = scene.sorted { $0.score > $1.score }

            let pageSizes: [Int]
            if let target = options.targetPageCount, totalPhotos > 0 {
                // Allocate this scene a share of the target proportional to its size.
                let share = Double(target) * Double(ranked.count) / Double(totalPhotos)
                let scenePages = max(1, Int(share.rounded()))
                pageSizes = distribute(photoCount: ranked.count,
                                       pageCount: scenePages,
                                       allowedSizes: options.allowedPageSizes)
            } else {
                pageSizes = pageSizesForScene(photoCount: ranked.count,
                                              maxPerPage: options.maxPhotosPerPage,
                                              seed: sceneIndex)
            }

            // Slice the ranked scene into per-page chunks.
            var cursor = 0
            var pages: [Page] = []
            for size in pageSizes {
                let end = min(cursor + size, ranked.count)
                let chunk = Array(ranked[cursor..<end])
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
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' -only-testing:SmartFotoTests/AutoLayoutPlannerTests`
Expected: PASS (including the existing variety/hero tests, which use the `nil` target path).

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/AutoLayoutPlanner.swift SmartFotoTests/AutoLayoutPlannerTests.swift
git commit -m "feat(ai): allocate book-level page budget to honor target page count"
```

---

## Task 4: Sort order in `AutoBuildService` (pure `makeScenes`)

**Files:**
- Modify: `SmartFoto/AI/AutoBuildService.swift`
- Test: `SmartFotoTests/AutoBuildScenesTests.swift` (new)

**Interfaces:**
- Consumes: `ScoredAsset` (incl. `name`), `BookSortOrder`, `AutoLayoutOptions`, `ChronologicalGrouper.cluster`.
- Produces: `AutoBuildService.makeScenes(_ scored: [ScoredAsset], options: AutoLayoutOptions) -> [[ScoredAsset]]` (`nonisolated static`).

- [ ] **Step 1: Write the failing test**

Create `SmartFotoTests/AutoBuildScenesTests.swift`:

```swift
import XCTest
@testable import SmartFoto

final class AutoBuildScenesTests: XCTestCase {
    private func asset(_ name: String, day: Int, score: Double) -> ScoredAsset {
        ScoredAsset(assetID: UUID(),
                    captureDate: Date(timeIntervalSince1970: TimeInterval(day * 86_400)),
                    score: score, name: name)
    }

    func testDateOrderGroupsIntoScenes() {
        var o = AutoLayoutOptions.default
        o.sortOrder = .date
        let scored = [asset("a", day: 0, score: 0.5), asset("b", day: 0, score: 0.9),
                      asset("c", day: 5, score: 0.3)]
        let scenes = AutoBuildService.makeScenes(scored, options: o)
        XCTAssertEqual(scenes.count, 2, "two days → two scenes")
    }

    func testNameOrderIsSingleSortedScene() {
        var o = AutoLayoutOptions.default
        o.sortOrder = .name
        let scored = [asset("c", day: 0, score: 0.1), asset("a", day: 9, score: 0.1),
                      asset("b", day: 3, score: 0.1)]
        let scenes = AutoBuildService.makeScenes(scored, options: o)
        XCTAssertEqual(scenes.count, 1)
        XCTAssertEqual(scenes[0].map { $0.name }, ["a", "b", "c"])
    }

    func testQualityOrderIsSingleDescendingScene() {
        var o = AutoLayoutOptions.default
        o.sortOrder = .quality
        let scored = [asset("x", day: 0, score: 0.2), asset("y", day: 0, score: 0.9),
                      asset("z", day: 0, score: 0.5)]
        let scenes = AutoBuildService.makeScenes(scored, options: o)
        XCTAssertEqual(scenes.count, 1)
        XCTAssertEqual(scenes[0].map { $0.name }, ["y", "z", "x"])
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' -only-testing:SmartFotoTests/AutoBuildScenesTests`
Expected: FAIL ("Type 'AutoBuildService' has no member 'makeScenes'").

- [ ] **Step 3: Implement**

In `SmartFoto/AI/AutoBuildService.swift`, add (inside `final class AutoBuildService`, as a `nonisolated static`):

```swift
    /// Builds the scene list per the chosen sort order. `.date` groups photos into
    /// chronological scenes; `.name`/`.quality` produce one flat, sorted scene.
    nonisolated static func makeScenes(_ scored: [ScoredAsset],
                                       options: AutoLayoutOptions) -> [[ScoredAsset]] {
        switch options.sortOrder {
        case .date:
            return ChronologicalGrouper.cluster(scored, gapSeconds: options.sceneGapSeconds)
        case .name:
            let sorted = scored.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return sorted.isEmpty ? [] : [sorted]
        case .quality:
            let sorted = scored.sorted { $0.score > $1.score }
            return sorted.isEmpty ? [] : [sorted]
        }
    }
```

In `runPipeline`, set `name` when building `ScoredAsset` and route scenes through `makeScenes`:

```swift
        let scored = keepers.map {
            ScoredAsset(assetID: $0.asset.id, captureDate: $0.asset.captureDate, score: $0.score,
                        imageAspect: $0.asset.pixelHeight > 0
                            ? Double($0.asset.pixelWidth) / Double($0.asset.pixelHeight) : 1.0,
                        focalPoint: $0.asset.focalPoint,
                        name: $0.asset.originalFileName)
        }
        let scenes = Self.makeScenes(scored, options: options)
```

(Remove the old `ChronologicalGrouper.cluster(...)` line it replaces.)

- [ ] **Step 4: Run tests to verify they pass**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' -only-testing:SmartFotoTests/AutoBuildScenesTests`
Expected: PASS. Confirm whole-module swiftc build exit 0.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/AutoBuildService.swift SmartFotoTests/AutoBuildScenesTests.swift
git commit -m "feat(ai): apply book sort order (date/name/quality) before planning"
```

---

## Task 5: Live kept-photo-count helper in `DuplicateGrouper`

**Files:**
- Modify: `SmartFoto/AI/DuplicateGrouper.swift`
- Test: `SmartFotoTests/DuplicateGrouperTests.swift` (append; create if absent)

**Interfaces:**
- Consumes: existing `dedupe(count:score:distance:threshold:)`.
- Produces: `DuplicateGrouper.keptCount(count: Int, score: (Int) -> Double, distance: (Int, Int) -> Float, threshold: Float) -> Int` — equals `dedupe(...).kept.count` for the same inputs.

- [ ] **Step 1: Write the failing test**

Append (or create) in `SmartFotoTests/DuplicateGrouperTests.swift`:

```swift
import XCTest
@testable import SmartFoto

final class DuplicateGrouperKeptCountTests: XCTestCase {
    func testKeptCountMatchesDedupe() {
        // 4 items; items 0&1 are near-duplicates (distance 0.1), others far.
        let scores: [Double] = [0.4, 0.9, 0.5, 0.7]
        let dist: (Int, Int) -> Float = { a, b in (a == 0 && b == 1) || (a == 1 && b == 0) ? 0.1 : 0.9 }
        let kept = DuplicateGrouper.keptCount(count: 4, score: { scores[$0] }, distance: dist, threshold: 0.35)
        let full = DuplicateGrouper.dedupe(count: 4, score: { scores[$0] }, distance: dist, threshold: 0.35)
        XCTAssertEqual(kept, full.kept.count)
        XCTAssertEqual(kept, 3) // 0&1 collapse to one
    }

    func testKeptCountRisesAsThresholdFalls() {
        let dist: (Int, Int) -> Float = { _, _ in 0.3 } // all within 0.35
        let aggressive = DuplicateGrouper.keptCount(count: 5, score: { Double($0) }, distance: dist, threshold: 0.35)
        let lenient = DuplicateGrouper.keptCount(count: 5, score: { Double($0) }, distance: dist, threshold: 0.2)
        XCTAssertLessThan(aggressive, lenient) // higher threshold drops more
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' -only-testing:SmartFotoTests/DuplicateGrouperKeptCountTests`
Expected: FAIL ("Type 'DuplicateGrouper' has no member 'keptCount'").

- [ ] **Step 3: Implement**

Add to `enum DuplicateGrouper`:

```swift
    /// Convenience for live UI previews: the number of photos that would remain
    /// after de-duplication at `threshold`. Same result as `dedupe(...).kept.count`.
    static func keptCount(count: Int,
                          score: (Int) -> Double,
                          distance: (Int, Int) -> Float,
                          threshold: Float) -> Int {
        dedupe(count: count, score: score, distance: distance, threshold: threshold).kept.count
    }
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' -only-testing:SmartFotoTests/DuplicateGrouperKeptCountTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/DuplicateGrouper.swift SmartFotoTests/DuplicateGrouperTests.swift
git commit -m "feat(ai): add DuplicateGrouper.keptCount for live duplicate preview"
```

---

## Task 6: `AutoBuildSettingsView` sheet

**Files:**
- Create: `SmartFoto/Views/AutoBuildSettingsView.swift`

**Interfaces:**
- Consumes: `AutoLayoutOptions`, `BookSortOrder`, `Asset`, `AutoLayoutPlanner.suggestedPageCount`, `DuplicateGrouper.keptCount`, `PhotoAnalyzer.vectorDistance(_:_:)`.
- Produces: `AutoBuildSettingsView(assets: [Asset], onBuild: (AutoLayoutOptions) -> Void, onCancel: () -> Void)`.

No unit test (SwiftUI view — compile-verified via whole-module swiftc, then live-checked in Task 7).

- [ ] **Step 1: Create the view**

Create `SmartFoto/Views/AutoBuildSettingsView.swift`:

```swift
import SwiftUI

/// Pre-build settings for Auto Build: page densities, target page count, live
/// duplicate sensitivity, and overall sort order. All previews use the analysis
/// already persisted on each `Asset` — no Vision is re-run here.
struct AutoBuildSettingsView: View {
    let assets: [Asset]
    let onBuild: (AutoLayoutOptions) -> Void
    let onCancel: () -> Void

    private static let sizeChoices = [1, 2, 3, 4, 6, 9, 12, 16]

    @State private var allowedSizes: Set<Int> = [1, 2, 3, 4]
    @State private var targetPages: Double = 20
    @State private var duplicateThreshold: Double = 0.35
    @State private var sortOrder: BookSortOrder = .date

    // Live de-dup preview.
    @State private var keptCount: Int = 0
    @State private var previewTask: Task<Void, Never>?

    private var sortedAllowed: [Int] { allowedSizes.sorted() }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Auto Build Settings").font(.title2).bold()

            // Photos per page
            VStack(alignment: .leading, spacing: 6) {
                Text("Photos per page").font(.headline)
                Text("Mix densities — heroes and grids in the same book.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(Self.sizeChoices, id: \.self) { size in
                        Toggle("\(size)", isOn: Binding(
                            get: { allowedSizes.contains(size) },
                            set: { on in
                                if on { allowedSizes.insert(size) }
                                else if allowedSizes.count > 1 { allowedSizes.remove(size) }
                            }
                        )).toggleStyle(.button)
                    }
                }
            }

            // Target page count
            VStack(alignment: .leading, spacing: 6) {
                Text("Target pages: \(Int(targetPages))").font(.headline)
                Slider(value: $targetPages, in: 20...200, step: 2)
            }

            // Duplicate sensitivity (live)
            VStack(alignment: .leading, spacing: 6) {
                Text("Duplicate sensitivity").font(.headline)
                Slider(value: $duplicateThreshold, in: 0.1...0.6)
                Text("Keeps \(keptCount) of \(assets.count) photos")
                    .font(.caption).foregroundStyle(.secondary)
            }

            // Sort order
            VStack(alignment: .leading, spacing: 6) {
                Text("Book order").font(.headline)
                Picker("Book order", selection: $sortOrder) {
                    Text("Date").tag(BookSortOrder.date)
                    Text("Name").tag(BookSortOrder.name)
                    Text("Quality").tag(BookSortOrder.quality)
                }.pickerStyle(.segmented).labelsHidden()
            }

            Divider()
            HStack {
                Text("≈ \(keptCount) photos · ~ \(Int(targetPages)) pages")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                Button("Build") { onBuild(makeOptions()) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(allowedSizes.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear {
            targetPages = Double(AutoLayoutPlanner.suggestedPageCount(
                photoCount: assets.count, allowedSizes: sortedAllowed))
            recomputeKept()
        }
        .onChange(of: duplicateThreshold) { _ in recomputeKept() }
    }

    private func makeOptions() -> AutoLayoutOptions {
        var o = AutoLayoutOptions.default
        o.allowedPageSizes = sortedAllowed
        o.targetPageCount = Int(targetPages)
        o.duplicateDistanceThreshold = Float(duplicateThreshold)
        o.sortOrder = sortOrder
        return o
    }

    /// Recompute kept-photo count off-main (debounced) from persisted prints.
    private func recomputeKept() {
        previewTask?.cancel()
        let snapshot = assets
        let threshold = Float(duplicateThreshold)
        previewTask = Task {
            try? await Task.sleep(nanoseconds: 120_000_000) // 120ms debounce
            if Task.isCancelled { return }
            let prints = snapshot.map { $0.featurePrint }
            let scores = snapshot.map { $0.qualityScore ?? 0.5 }
            let count = DuplicateGrouper.keptCount(
                count: snapshot.count,
                score: { scores[$0] },
                distance: { PhotoAnalyzer.vectorDistance(prints[$0], prints[$1]) },
                threshold: threshold)
            await MainActor.run { self.keptCount = count }
        }
    }
}
```

- [ ] **Step 2: Verify it compiles**

Run: `swiftc -sdk $(xcrun --sdk macosx --show-sdk-path) -target arm64-apple-macos14.0 $(find SmartFoto -name '*.swift') -o /tmp/smartfoto-build-check`
Expected: exit 0. (If `PhotoAnalyzer.vectorDistance` signature differs, match it — it's `static func vectorDistance(_ a: [Float]?, _ b: [Float]?) -> Float`.)

- [ ] **Step 3: Run xcodegen + full test suite (no regressions)**

Run: `xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS'`
Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 4: Commit**

```bash
git add SmartFoto/Views/AutoBuildSettingsView.swift SmartFoto.xcodeproj
git commit -m "feat(ui): Auto Build settings sheet with live duplicate preview"
```

---

## Task 7: Wire `ProjectWindow` + messaging fix (Part 1)

**Files:**
- Modify: `SmartFoto/Views/ProjectWindow.swift` (Auto Build state, sheet, `runAutoBuild`, overlay text)
- Modify: `SmartFoto/AI/AutoBuildService.swift` (invariant comment)

**Interfaces:**
- Consumes: `AutoBuildSettingsView`, `AutoBuildService.buildSuggestion(for:options:)`.

No unit test (UI wiring); verified by build + full suite + live run.

- [ ] **Step 1: Add settings-sheet state and presentation**

In `SmartFoto/Views/ProjectWindow.swift`, add near the Auto Build state (around line 78):

```swift
    /// True while the Auto Build settings sheet is shown.
    @State private var showAutoBuildSettings: Bool = false
```

Add a sheet presentation alongside the other `.sheet` modifiers (near line 158):

```swift
        .sheet(isPresented: $showAutoBuildSettings) {
            AutoBuildSettingsView(
                assets: document.project.assets,
                onBuild: { options in
                    showAutoBuildSettings = false
                    runAutoBuild(options: options)
                },
                onCancel: { showAutoBuildSettings = false }
            )
        }
```

- [ ] **Step 2: Make the toolbar button open the sheet, and relabel the overlay**

Change the Auto Build button action (line 116) from `runAutoBuild()` to:

```swift
                    showAutoBuildSettings = true
```

Change the overlay text (line 173) from `"Analyzing photos…"` to:

```swift
                ProgressView("Composing your book…")
```

- [ ] **Step 3: Update `runAutoBuild` to take options**

Replace `runAutoBuild()` (lines 479-487) with:

```swift
    /// Kicks off the on-device auto-build pipeline with the chosen settings and
    /// shows the review sheet. Reuses analysis persisted at import — no re-analysis.
    private func runAutoBuild(options: AutoLayoutOptions) {
        isAutoBuilding = true
        let service = AutoBuildService()
        Task {
            let suggestion = await service.buildSuggestion(for: document, options: options)
            autoBuildSuggestion = suggestion
            isAutoBuilding = false
        }
    }
```

- [ ] **Step 4: Add the invariant comment (Part 1)**

In `SmartFoto/AI/AutoBuildService.swift`, above `runPipeline`'s `for asset in assets` loop, ensure this comment is present (extend the existing one if needed):

```swift
        // INVARIANT: consume analysis persisted at import (qualityScore /
        // featurePrint / focalPoint). Only fall back to analyzer.analyze for
        // assets missing it (legacy projects); never re-analyze already-analyzed
        // photos — Auto Build must not be a second per-photo Vision pass.
```

- [ ] **Step 5: Build, run full suite, and live-verify**

Run: `swiftc -sdk $(xcrun --sdk macosx --show-sdk-path) -target arm64-apple-macos14.0 $(find SmartFoto -name '*.swift') -o /tmp/smartfoto-build-check` (exit 0), then
`xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS'` (`** TEST SUCCEEDED **`).
Then build into the app bundle and run:
`cp /tmp/smartfoto-build-check /tmp/SmartFoto.app/Contents/MacOS/SmartFoto && codesign --force --deep --sign - /tmp/SmartFoto.app && pkill -f SmartFoto.app; open /tmp/SmartFoto.app`
Live check: Auto Build button opens the settings sheet; toggling page sizes (incl. 9/16), moving the duplicate slider updates "Keeps N of M", Build produces spreads; overlay reads "Composing your book…". Capture with `screencapture -x /tmp/shot.png` and Read it.

- [ ] **Step 6: Commit**

```bash
git add SmartFoto/Views/ProjectWindow.swift SmartFoto/AI/AutoBuildService.swift
git commit -m "feat(ui): present Auto Build settings sheet; relabel build overlay"
```

---

## Task 8: PR

- [ ] **Step 1: Push and open PR**

```bash
git push -u origin feature/auto-build-settings
gh pr create --title "Auto Build settings sheet + single-pass analysis messaging" --body "$(cat <<'EOF'
## Summary
- Adds a pre-build **Auto Build settings sheet**: photos-per-page (1–16, multi-select), target page count (page count is the goal), live duplicate-sensitivity slider, and book sort order (Date/Name/Quality).
- Page-count-driven `distribute(...)` exercises the previously-dormant procedural 5–16 layout path when larger page sizes are selected.
- Fixes the misleading "Analyzing photos…" overlay → "Composing your book…"; documents the no-re-analysis invariant. Per-photo Vision still runs only once, at import.

## Testing
- New/extended unit tests: AutoLayoutOptions, distribute/suggestedPageCount, target-page-budget planning, sort-order scenes, DuplicateGrouper.keptCount.
- Full suite: `** TEST SUCCEEDED **`. Live-verified the sheet + build.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
EOF
)"
```

- [ ] **Step 2: Merge after review**

```bash
gh pr merge --merge --delete-branch
git checkout main -q && git fetch origin -q && git merge --ff-only origin/main -q
```

---

## Self-Review Notes

- **Spec coverage:** Part 1 messaging (Task 7 steps 2,4); page-sizes chips (Task 6); target page count as goal (Tasks 2,3); live duplicate slider (Tasks 5,6); sort order (Task 4); `AutoLayoutOptions` extension + derived `maxPhotosPerPage` (Task 1); procedural path activation (Tasks 2,3 via `distribute` + existing `makePage`). All covered.
- **Type consistency:** `allowedPageSizes`, `targetPageCount`, `sortOrder`, `maxPhotosPerPage` (computed), `BookSortOrder{date,name,quality}`, `ScoredAsset.name`, `distribute(photoCount:pageCount:allowedSizes:)`, `suggestedPageCount(photoCount:allowedSizes:)`, `makeScenes(_:options:)`, `keptCount(count:score:distance:threshold:)`, `buildSuggestion(for:options:)` — used consistently across tasks.
- **No-drop invariant:** `distribute` always sums to `photoCount`; `plan` chunking clamps to `ranked.count`.
