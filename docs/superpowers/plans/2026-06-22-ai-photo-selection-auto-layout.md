# AI Photo Selection + Auto-Layout Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an "Auto Build" action that ranks the imported photos on-device, drops duplicates and weak shots, groups the keepers chronologically into scenes, and generates fresh spreads with count-matched layouts — surfaced in a reviewable suggestion sheet before it touches the document.

**Architecture:** A layered pipeline. Pure value-type stages (sharpness scoring, composite scoring, duplicate grouping, chronological clustering, layout planning) are unit-tested with XCTest and have **zero** dependency on Vision/AppKit. A thin Vision wrapper (`PhotoAnalyzer`) turns a `CGImage` into a `PhotoMetrics` + feature print on-device. An async `AutoBuildService` orchestrates: load thumbnails → analyze off-main → dedup → score → cluster → plan → return a `AutoBuildSuggestion`. The UI is a toolbar button + a review sheet (mirroring the existing `SoftProofView` pattern) that applies the planned spreads to `document.project` on confirm, preserving the cover spread and the Blurb 20-page minimum.

**Tech Stack:** Swift 5.9, SwiftUI, macOS 14 (arm64). Apple **Vision** (`VNDetectFaceRectanglesRequest`, `VNGenerateAttentionBasedSaliencyImageRequest`, `VNGenerateImageFeaturePrintRequest`) — all on-device, no network, no API key. CoreGraphics/ImageIO for pixel access. XCTest for the pure stages.

---

## Context

The book editor is complete through M0–M12 (model, import, canvas editing, templates, drag/drop, export, soft proof). Photos are imported into `BookProject.assets` as `Asset` values:

- `Asset`: `id: UUID`, `originalFileName: String`, `relativePath: String`, `thumbnailRelativePath: String`, `pixelWidth: Int`, `pixelHeight: Int`, `captureDate: Date?`. Helper `placedDPI(frameWidthInches:frameHeightInches:) -> Double?`. **No quality/score metadata exists.**
- Image bytes live on the document: `document.pendingThumbnailData[asset.thumbnailRelativePath] -> Data?` (small, fast — used for scoring) and `document.pendingAssetData[asset.relativePath] -> Data?` (full-res). `AssetImageProvider.shared.image(for:in:) -> NSImage?` resolves either.
- `LayoutTemplate.builtIn` has count-matched templates for 1…16 photos. `LayoutTemplate.template(forPhotoCount:) -> LayoutTemplate` picks the natural one. `template.reflowedFrames(from:) -> [PhotoFrame]` builds empty frames per slot. `Page.applyTemplate(_:)` switches a page's template carrying assignments forward; `Page.photoCount` counts filled frames.
- `PhotoFrame`: `slotIndex: Int`, `assetID: UUID?`, `transform: PhotoTransform` (`.identity` = aspect-fill).
- `Spread`: `id`, `isCover: Bool`, `leftPage: Page`, `rightPage: Page`. Factories `Spread.makeCover()`, `Spread.makeBlank()`. `BookProject.new(spec:)` seeds 1 cover + 10 blank interior spreads (Blurb requires ≥20 interior pages = 10 spreads).
- `BookProject.spreads` and `document.project` are mutable `var`s (ProjectWindow already mutates `document.project.spreads[idx]...`).

**Confirmed design decisions:**
1. **Ranking engine:** Apple Vision on-device (faces + saliency + sharpness + feature-print dedup). No network/API key.
2. **Auto-layout scope:** Generate fresh spreads sized to the selection (preserve the existing cover spread; replace interior spreads).
3. **User control:** Reviewable suggestion sheet (shows kept photos + dropped photos with reasons) before applying.
4. **Grouping:** Chronological — cluster by `captureDate` gaps into scenes; one scene flows across consecutive spreads.

**macOS 14 note:** `VNCalculateImageAestheticsScoresRequest` is macOS 15+ and is **not** used. The composite "quality" score is built from sharpness (Laplacian variance), face presence/size, saliency focus, and resolution adequacy — all available on macOS 14.

---

## File Structure

New directory `SmartFoto/AI/` holds the pipeline. Pure stages first, Vision + orchestration last, UI in `Views/`.

- `SmartFoto/AI/PhotoMetrics.swift` — value types: `PhotoMetrics`, `ScoredAsset`, `AutoLayoutOptions`, `DropReason`. No imports beyond Foundation/CoreGraphics.
- `SmartFoto/AI/SharpnessScorer.swift` — pure Laplacian-variance sharpness from a grayscale buffer. Testable with synthetic arrays.
- `SmartFoto/AI/PhotoScoring.swift` — pure composite score from `PhotoMetrics`. Testable.
- `SmartFoto/AI/ChronologicalGrouper.swift` — pure scene clustering by capture-date gap. Testable.
- `SmartFoto/AI/DuplicateGrouper.swift` — pure near-duplicate grouping given a distance closure; keeps best per group. Testable.
- `SmartFoto/AI/AutoLayoutPlanner.swift` — pure: scenes + cover + options → `[Spread]`. The heart. Testable.
- `SmartFoto/AI/PhotoAnalyzer.swift` — Vision wrapper: `CGImage` → `PhotoMetrics` + `VNFeaturePrintObservation`. Manual/integration verified.
- `SmartFoto/AI/AutoBuildService.swift` — async `@MainActor` orchestrator → `AutoBuildSuggestion`. Manual verified.
- `SmartFoto/Views/AutoBuildSuggestionView.swift` — review sheet. Manual verified.
- Modify `SmartFoto/Views/ProjectWindow.swift` — toolbar "Auto Build" button, `@State`, `.sheet`, apply-on-confirm.

Tests (in `SmartFotoTests/`): `SharpnessScorerTests.swift`, `PhotoScoringTests.swift`, `ChronologicalGrouperTests.swift`, `DuplicateGrouperTests.swift`, `AutoLayoutPlannerTests.swift`.

---

## Verification commands (used throughout)

**Whole-module compile (authoritative; SourceKit cross-file errors are false positives):**
```bash
swiftc -sdk $(xcrun --sdk macosx --show-sdk-path) -target arm64-apple-macos14.0 \
  $(find SmartFoto -name '*.swift') -o /tmp/smartfoto-build-check
```
Expected: exit 0, no diagnostics.

**Tests:**
```bash
xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto \
  -destination 'platform=macOS' 2>&1 | tail -30
```
Expected: `** TEST SUCCEEDED **`.

**Run for screenshot verification (Vision/UI milestones):** rebuild as above, copy into `/tmp/SmartFoto.app/Contents/MacOS/SmartFoto`, `codesign --force --deep --sign - /tmp/SmartFoto.app`, relaunch `nohup /tmp/SmartFoto.app/Contents/MacOS/SmartFoto > /tmp/smartfoto.log 2>&1 &`.

---

## Milestone A — Pure scoring foundations

Value types + sharpness + composite score. No Vision, no UI. PR: `feature/ai-scoring-foundations`.

### Task A1: Value types — PhotoMetrics & friends

**Files:**
- Create: `SmartFoto/AI/PhotoMetrics.swift`

- [ ] **Step 1: Write the file**

```swift
import Foundation
import CoreGraphics

/// On-device quality signals computed for a single photo by `PhotoAnalyzer`.
/// All values are normalised to a 0…1 range unless noted, so `PhotoScoring`
/// can combine them without per-field calibration.
struct PhotoMetrics: Equatable {
    /// Laplacian-variance sharpness, normalised to 0…1 (1 = very sharp).
    var sharpness: Double
    /// Number of detected faces.
    var faceCount: Int
    /// Total fraction of the image area covered by face bounding boxes (0…1).
    var faceAreaFraction: Double
    /// Fraction of the image covered by the salient region(s) (0…1).
    var saliencyCoverage: Double
    /// Image resolution in megapixels (NOT normalised — raw MP).
    var megapixels: Double

    static let zero = PhotoMetrics(
        sharpness: 0, faceCount: 0, faceAreaFraction: 0,
        saliencyCoverage: 0, megapixels: 0
    )
}

/// The minimal, Vision-free record the layout planner consumes. Carrying only
/// id + date + score keeps `AutoLayoutPlanner` and its tests free of any
/// AppKit/Vision dependency.
struct ScoredAsset: Equatable {
    let assetID: UUID
    let captureDate: Date?
    /// Composite 0…1 quality score from `PhotoScoring.composite`.
    let score: Double
}

/// Tunables for the auto-build pipeline.
struct AutoLayoutOptions: Equatable {
    /// Maximum photos placed on a single page (each spread has two pages).
    var maxPhotosPerPage: Int = 4
    /// Minimum interior spreads to keep (Blurb requires ≥20 interior pages).
    var minInteriorSpreads: Int = 10
    /// Photos scoring below this are dropped as low quality.
    var minQualityScore: Double = 0.25
    /// Capture-date gap (seconds) above which a new scene starts.
    var sceneGapSeconds: TimeInterval = 30 * 60
    /// Feature-print distance below which two photos are treated as duplicates.
    var duplicateDistanceThreshold: Float = 0.35

    static let `default` = AutoLayoutOptions()
}

/// Why a photo was excluded from the generated book.
enum DropReason: Equatable {
    /// A near-duplicate of the kept photo with this id (higher-scored sibling).
    case duplicate(of: UUID)
    /// Composite score fell below `AutoLayoutOptions.minQualityScore`.
    case lowQuality(score: Double)
}
```

- [ ] **Step 2: Verify it compiles**

Run the whole-module compile command. Expected: exit 0.

- [ ] **Step 3: Commit**

```bash
git add SmartFoto/AI/PhotoMetrics.swift
git commit -m "feat(ai): add PhotoMetrics, ScoredAsset, AutoLayoutOptions value types"
```

### Task A2: SharpnessScorer

**Files:**
- Create: `SmartFoto/AI/SharpnessScorer.swift`
- Test: `SmartFotoTests/SharpnessScorerTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import XCTest
@testable import SmartFoto

final class SharpnessScorerTests: XCTestCase {

    func testFlatImageHasZeroVariance() {
        let gray = [Double](repeating: 0.5, count: 8 * 8)
        let v = SharpnessScorer.laplacianVariance(gray: gray, width: 8, height: 8)
        XCTAssertEqual(v, 0, accuracy: 1e-9)
    }

    func testCheckerboardHasHighVariance() {
        var gray = [Double](repeating: 0, count: 8 * 8)
        for y in 0..<8 { for x in 0..<8 { gray[y * 8 + x] = (x + y) % 2 == 0 ? 0 : 1 } }
        let v = SharpnessScorer.laplacianVariance(gray: gray, width: 8, height: 8)
        XCTAssertGreaterThan(v, 1.0)
    }

    func testSharperImageScoresHigher() {
        let flat = [Double](repeating: 0.5, count: 8 * 8)
        var edge = [Double](repeating: 0, count: 8 * 8)
        for y in 0..<8 { for x in 0..<8 { edge[y * 8 + x] = x < 4 ? 0 : 1 } }
        XCTAssertLessThan(
            SharpnessScorer.normalized(gray: flat, width: 8, height: 8),
            SharpnessScorer.normalized(gray: edge, width: 8, height: 8)
        )
    }

    func testNormalizedIsBounded() {
        var gray = [Double](repeating: 0, count: 8 * 8)
        for i in gray.indices { gray[i] = i % 2 == 0 ? 0 : 1 }
        let n = SharpnessScorer.normalized(gray: gray, width: 8, height: 8)
        XCTAssertGreaterThanOrEqual(n, 0)
        XCTAssertLessThanOrEqual(n, 1)
    }
}
```

- [ ] **Step 2: Run it to confirm it fails**

```bash
xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' \
  -only-testing:SmartFotoTests/SharpnessScorerTests 2>&1 | tail -20
```
Expected: FAIL — `cannot find 'SharpnessScorer' in scope`.

- [ ] **Step 3: Write the implementation**

```swift
import Foundation

/// Pure sharpness scoring from a grayscale buffer (row-major, values 0…1).
///
/// Uses the variance of the discrete Laplacian — the standard "is this in
/// focus?" metric. A flat region has ~0 variance; crisp edges produce high
/// variance. `PhotoAnalyzer` downsamples each photo to a small grayscale
/// buffer and calls in here, keeping all the math unit-testable.
enum SharpnessScorer {

    /// Variance of the 4-neighbour Laplacian over interior pixels.
    static func laplacianVariance(gray: [Double], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, gray.count == width * height else { return 0 }
        var lap: [Double] = []
        lap.reserveCapacity((width - 2) * (height - 2))
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let c = gray[y * width + x]
                let up = gray[(y - 1) * width + x]
                let down = gray[(y + 1) * width + x]
                let left = gray[y * width + (x - 1)]
                let right = gray[y * width + (x + 1)]
                lap.append(up + down + left + right - 4 * c)
            }
        }
        guard !lap.isEmpty else { return 0 }
        let mean = lap.reduce(0, +) / Double(lap.count)
        let variance = lap.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(lap.count)
        return variance
    }

    /// Maps Laplacian variance to a bounded 0…1 sharpness score. The knee
    /// constant maps "moderately sharp" content to ~0.5; very crisp edges
    /// saturate toward 1.
    static func normalized(gray: [Double], width: Int, height: Int) -> Double {
        let v = laplacianVariance(gray: gray, width: width, height: height)
        let knee = 0.05
        return v / (v + knee)
    }
}
```

- [ ] **Step 4: Run the tests to confirm they pass**

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' \
  -only-testing:SmartFotoTests/SharpnessScorerTests 2>&1 | tail -20
```
Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/SharpnessScorer.swift SmartFotoTests/SharpnessScorerTests.swift
git commit -m "feat(ai): add pure Laplacian-variance SharpnessScorer with tests"
```

### Task A3: PhotoScoring composite

**Files:**
- Create: `SmartFoto/AI/PhotoScoring.swift`
- Test: `SmartFotoTests/PhotoScoringTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import XCTest
@testable import SmartFoto

final class PhotoScoringTests: XCTestCase {

    private func metrics(
        sharpness: Double = 0.5, faceCount: Int = 0, faceAreaFraction: Double = 0,
        saliencyCoverage: Double = 0.3, megapixels: Double = 12
    ) -> PhotoMetrics {
        PhotoMetrics(sharpness: sharpness, faceCount: faceCount,
                     faceAreaFraction: faceAreaFraction,
                     saliencyCoverage: saliencyCoverage, megapixels: megapixels)
    }

    func testScoreIsBetweenZeroAndOne() {
        let s = PhotoScoring.composite(metrics())
        XCTAssertGreaterThanOrEqual(s, 0)
        XCTAssertLessThanOrEqual(s, 1)
    }

    func testSharperPhotoScoresHigher() {
        let blurry = PhotoScoring.composite(metrics(sharpness: 0.1))
        let sharp = PhotoScoring.composite(metrics(sharpness: 0.9))
        XCTAssertGreaterThan(sharp, blurry)
    }

    func testFacePresenceBoostsScore() {
        let noFace = PhotoScoring.composite(metrics(faceCount: 0, faceAreaFraction: 0))
        let withFace = PhotoScoring.composite(metrics(faceCount: 1, faceAreaFraction: 0.15))
        XCTAssertGreaterThan(withFace, noFace)
    }

    func testLowResolutionReducesScore() {
        let lowRes = PhotoScoring.composite(metrics(megapixels: 0.3))
        let hiRes = PhotoScoring.composite(metrics(megapixels: 24))
        XCTAssertGreaterThan(hiRes, lowRes)
    }
}
```

- [ ] **Step 2: Run it to confirm it fails**

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' \
  -only-testing:SmartFotoTests/PhotoScoringTests 2>&1 | tail -20
```
Expected: FAIL — `cannot find 'PhotoScoring' in scope`.

- [ ] **Step 3: Write the implementation**

```swift
import Foundation

/// Pure composite quality score (0…1) combining the on-device signals in
/// `PhotoMetrics`. Weights are deliberately simple and sum to 1; tune by
/// adjusting the constants here (covered by `PhotoScoringTests`).
enum PhotoScoring {

    static func composite(_ m: PhotoMetrics) -> Double {
        // Sharpness dominates — out-of-focus shots are the most common reject.
        let sharpness = clamp(m.sharpness)

        // Face presence: a visible, reasonably-sized face is a strong "keeper"
        // signal. Cap the area contribution so a single huge face ≈ a group.
        let faceSignal = m.faceCount > 0 ? clamp(0.4 + min(m.faceAreaFraction, 0.3) / 0.3 * 0.6) : 0

        // Saliency focus: a well-composed shot has a clear subject covering a
        // meaningful but not overwhelming fraction. Peak around 0.4 coverage.
        let focus = 1.0 - min(1.0, abs(clamp(m.saliencyCoverage) - 0.4) / 0.4)

        // Resolution adequacy: ramps to full credit by ~8 MP.
        let resolution = clamp(m.megapixels / 8.0)

        let score = 0.45 * sharpness
                  + 0.25 * faceSignal
                  + 0.15 * focus
                  + 0.15 * resolution
        return clamp(score)
    }

    private static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
}
```

- [ ] **Step 4: Run the tests to confirm they pass**

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' \
  -only-testing:SmartFotoTests/PhotoScoringTests 2>&1 | tail -20
```
Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/PhotoScoring.swift SmartFotoTests/PhotoScoringTests.swift
git commit -m "feat(ai): add pure PhotoScoring composite with tests"
```

### Task A4: Open the Milestone A PR

- [ ] **Step 1: Full build + full test suite**

Run the whole-module compile, then the full test command (no `-only-testing`). Expected: exit 0 and `** TEST SUCCEEDED **`.

- [ ] **Step 2: Push and open PR**

```bash
git push -u origin feature/ai-scoring-foundations
gh pr create --title "AI scoring foundations: metrics, sharpness, composite score" \
  --body "Pure, Vision-free scoring stages for AI photo selection. Adds PhotoMetrics/ScoredAsset/AutoLayoutOptions, SharpnessScorer (Laplacian variance), and PhotoScoring.composite. Fully unit-tested.

🤖 Generated with [Claude Code](https://claude.com/claude-code)"
```

---

## Milestone B — Grouping (chronological + duplicates)

Pure grouping stages. PR: `feature/ai-grouping`.

### Task B1: ChronologicalGrouper

**Files:**
- Create: `SmartFoto/AI/ChronologicalGrouper.swift`
- Test: `SmartFotoTests/ChronologicalGrouperTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import XCTest
@testable import SmartFoto

final class ChronologicalGrouperTests: XCTestCase {

    private func asset(_ secondsFromNow: TimeInterval?, score: Double = 0.5) -> ScoredAsset {
        ScoredAsset(assetID: UUID(),
                    captureDate: secondsFromNow.map { Date(timeIntervalSince1970: $0) },
                    score: score)
    }

    func testSplitsOnLargeGap() {
        let items = [asset(0), asset(60), asset(120),          // scene 1
                     asset(5000), asset(5060)]                  // scene 2 (gap > 30 min)
        let scenes = ChronologicalGrouper.cluster(items, gapSeconds: 30 * 60)
        XCTAssertEqual(scenes.count, 2)
        XCTAssertEqual(scenes[0].count, 3)
        XCTAssertEqual(scenes[1].count, 2)
    }

    func testSortsByDateBeforeClustering() {
        let items = [asset(5000), asset(0), asset(60)]
        let scenes = ChronologicalGrouper.cluster(items, gapSeconds: 30 * 60)
        XCTAssertEqual(scenes.count, 2)
        XCTAssertEqual(scenes[0].count, 2) // the two close-together early shots
        XCTAssertEqual(scenes[1].count, 1)
    }

    func testNilDatesFormTrailingScene() {
        let items = [asset(0), asset(60), asset(nil), asset(nil)]
        let scenes = ChronologicalGrouper.cluster(items, gapSeconds: 30 * 60)
        XCTAssertEqual(scenes.count, 2)
        XCTAssertEqual(scenes.last?.count, 2)
        XCTAssertNil(scenes.last?.first?.captureDate)
    }

    func testEmptyInputProducesNoScenes() {
        XCTAssertTrue(ChronologicalGrouper.cluster([], gapSeconds: 1800).isEmpty)
    }
}
```

- [ ] **Step 2: Run it to confirm it fails**

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' \
  -only-testing:SmartFotoTests/ChronologicalGrouperTests 2>&1 | tail -20
```
Expected: FAIL — `cannot find 'ChronologicalGrouper' in scope`.

- [ ] **Step 3: Write the implementation**

```swift
import Foundation

/// Pure clustering of scored photos into chronological "scenes" by capture-date
/// gaps. Photos without a `captureDate` are kept together as a trailing scene so
/// they are never interleaved with dated shots in an arbitrary order.
enum ChronologicalGrouper {

    static func cluster(_ items: [ScoredAsset], gapSeconds: TimeInterval) -> [[ScoredAsset]] {
        guard !items.isEmpty else { return [] }

        let dated = items.filter { $0.captureDate != nil }
            .sorted { $0.captureDate! < $1.captureDate! }
        let undated = items.filter { $0.captureDate == nil }

        var scenes: [[ScoredAsset]] = []
        var current: [ScoredAsset] = []
        var lastDate: Date?

        for item in dated {
            let date = item.captureDate!
            if let last = lastDate, date.timeIntervalSince(last) > gapSeconds {
                scenes.append(current)
                current = []
            }
            current.append(item)
            lastDate = date
        }
        if !current.isEmpty { scenes.append(current) }
        if !undated.isEmpty { scenes.append(undated) }
        return scenes
    }
}
```

- [ ] **Step 4: Run the tests to confirm they pass**

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' \
  -only-testing:SmartFotoTests/ChronologicalGrouperTests 2>&1 | tail -20
```
Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/ChronologicalGrouper.swift SmartFotoTests/ChronologicalGrouperTests.swift
git commit -m "feat(ai): add pure ChronologicalGrouper with tests"
```

### Task B2: DuplicateGrouper

**Files:**
- Create: `SmartFoto/AI/DuplicateGrouper.swift`
- Test: `SmartFotoTests/DuplicateGrouperTests.swift`

The grouper is pure: it takes a `count`, a `score(index)` closure, a `distance(i, j)` closure, and a threshold. It greedily forms groups of mutually-near items and keeps the highest-scored member of each group, reporting the rest as dropped. Decoupling from `VNFeaturePrintObservation` via closures makes it testable with a synthetic distance matrix.

- [ ] **Step 1: Write the failing test**

```swift
import XCTest
@testable import SmartFoto

final class DuplicateGrouperTests: XCTestCase {

    func testNoDuplicatesKeepsEverything() {
        let scores = [0.5, 0.6, 0.7]
        let result = DuplicateGrouper.dedupe(
            count: 3,
            score: { scores[$0] },
            distance: { _, _ in 1.0 },   // all far apart
            threshold: 0.35
        )
        XCTAssertEqual(result.kept.sorted(), [0, 1, 2])
        XCTAssertTrue(result.dropped.isEmpty)
    }

    func testKeepsBestOfADuplicatePair() {
        let scores = [0.4, 0.9]
        let result = DuplicateGrouper.dedupe(
            count: 2,
            score: { scores[$0] },
            distance: { _, _ in 0.1 },   // near-duplicate
            threshold: 0.35
        )
        XCTAssertEqual(result.kept, [1])
        XCTAssertEqual(result.dropped.count, 1)
        XCTAssertEqual(result.dropped.first?.index, 0)
        XCTAssertEqual(result.dropped.first?.keptRepresentative, 1)
    }

    func testThreeWayBurstKeepsSingleBest() {
        let scores = [0.3, 0.8, 0.5]
        let result = DuplicateGrouper.dedupe(
            count: 3,
            score: { scores[$0] },
            distance: { _, _ in 0.05 },  // all near-duplicates
            threshold: 0.35
        )
        XCTAssertEqual(result.kept, [1])
        XCTAssertEqual(result.dropped.count, 2)
        XCTAssertTrue(result.dropped.allSatisfy { $0.keptRepresentative == 1 })
    }
}
```

- [ ] **Step 2: Run it to confirm it fails**

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' \
  -only-testing:SmartFotoTests/DuplicateGrouperTests 2>&1 | tail -20
```
Expected: FAIL — `cannot find 'DuplicateGrouper' in scope`.

- [ ] **Step 3: Write the implementation**

```swift
import Foundation

/// Pure near-duplicate grouping. Given pairwise distances (smaller = more
/// similar), it forms connected groups of items within `threshold` of each
/// other and keeps the highest-scored member per group. Independent of Vision
/// so it can be unit-tested with a synthetic distance closure; `AutoBuildService`
/// supplies a closure backed by `VNFeaturePrintObservation.computeDistance`.
enum DuplicateGrouper {

    struct Dropped: Equatable {
        let index: Int
        /// The kept item this one was a duplicate of.
        let keptRepresentative: Int
    }

    struct Result: Equatable {
        var kept: [Int]
        var dropped: [Dropped]
    }

    static func dedupe(
        count: Int,
        score: (Int) -> Double,
        distance: (Int, Int) -> Float,
        threshold: Float
    ) -> Result {
        guard count > 0 else { return Result(kept: [], dropped: []) }

        // Union-find to merge items linked by a sub-threshold distance.
        var parent = Array(0..<count)
        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r { parent[r] = parent[parent[r]]; r = parent[r] }
            return r
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[ra] = rb }
        }
        if count > 1 {
            for i in 0..<(count - 1) {
                for j in (i + 1)..<count where distance(i, j) < threshold {
                    union(i, j)
                }
            }
        }

        // Bucket by group root, pick the best-scored representative per bucket.
        var groups: [Int: [Int]] = [:]
        for i in 0..<count { groups[find(i), default: []].append(i) }

        var kept: [Int] = []
        var dropped: [Dropped] = []
        for (_, members) in groups {
            let best = members.max { score($0) < score($1) }!
            kept.append(best)
            for m in members where m != best {
                dropped.append(Dropped(index: m, keptRepresentative: best))
            }
        }
        kept.sort()
        dropped.sort { $0.index < $1.index }
        return Result(kept: kept, dropped: dropped)
    }
}
```

- [ ] **Step 4: Run the tests to confirm they pass**

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' \
  -only-testing:SmartFotoTests/DuplicateGrouperTests 2>&1 | tail -20
```
Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/DuplicateGrouper.swift SmartFotoTests/DuplicateGrouperTests.swift
git commit -m "feat(ai): add pure DuplicateGrouper (union-find, best-per-group) with tests"
```

### Task B3: Open the Milestone B PR

- [ ] **Step 1: Full build + full test suite.** Expected: exit 0, `** TEST SUCCEEDED **`.
- [ ] **Step 2: Push and open PR**

```bash
git push -u origin feature/ai-grouping
gh pr create --title "AI grouping: chronological scenes + duplicate de-dup" \
  --body "Pure grouping stages for AI photo selection: ChronologicalGrouper (capture-date gap clustering, undated trailing scene) and DuplicateGrouper (union-find, keep best per burst). Fully unit-tested.

🤖 Generated with [Claude Code](https://claude.com/claude-code)"
```

---

## Milestone C — AutoLayoutPlanner (the heart)

Pure transformation: scenes + cover spread + options → `[Spread]`. PR: `feature/ai-layout-planner`.

**Algorithm:** For each scene, split its (already-scored) photos into pages of at most `maxPhotosPerPage`, distributing as evenly as possible; pair pages into spreads (page 1 = left, page 2 = right; an odd final page leaves a blank right). Per page, pick `LayoutTemplate.template(forPhotoCount: n)`, build frames via `applyTemplate`, then assign asset IDs to frames **best-score-first into slot order** (slot 0 is the hero in every built-in template). Prepend the existing cover spread. If the result has fewer than `minInteriorSpreads` interior spreads, pad with `Spread.makeBlank()`.

### Task C1: Page packing helper

**Files:**
- Create: `SmartFoto/AI/AutoLayoutPlanner.swift`
- Test: `SmartFotoTests/AutoLayoutPlannerTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
import XCTest
@testable import SmartFoto

final class AutoLayoutPlannerTests: XCTestCase {

    func testPackEvenlyDistributesPages() {
        // 7 photos, max 4 per page → pages of [4, 3] (balanced, ≤ max).
        let pages = AutoLayoutPlanner.packPages(photoCount: 7, maxPerPage: 4)
        XCTAssertEqual(pages, [4, 3])
    }

    func testPackSinglePageWhenUnderMax() {
        XCTAssertEqual(AutoLayoutPlanner.packPages(photoCount: 3, maxPerPage: 4), [3])
    }

    func testPackThreePagesBalanced() {
        // 10 photos, max 4 → [4, 3, 3].
        XCTAssertEqual(AutoLayoutPlanner.packPages(photoCount: 10, maxPerPage: 4), [4, 3, 3])
    }

    func testPackZeroPhotosIsEmpty() {
        XCTAssertEqual(AutoLayoutPlanner.packPages(photoCount: 0, maxPerPage: 4), [])
    }
}
```

- [ ] **Step 2: Run it to confirm it fails**

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
  -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' \
  -only-testing:SmartFotoTests/AutoLayoutPlannerTests 2>&1 | tail -20
```
Expected: FAIL — `cannot find 'AutoLayoutPlanner' in scope`.

- [ ] **Step 3: Write the implementation (packing only for now)**

```swift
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
}
```

- [ ] **Step 4: Run the tests to confirm they pass.** Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/AutoLayoutPlanner.swift SmartFotoTests/AutoLayoutPlannerTests.swift
git commit -m "feat(ai): add AutoLayoutPlanner.packPages with tests"
```

### Task C2: Build a page from photos

**Files:**
- Modify: `SmartFoto/AI/AutoLayoutPlanner.swift`
- Modify: `SmartFotoTests/AutoLayoutPlannerTests.swift`

- [ ] **Step 1: Add the failing test**

Append to `AutoLayoutPlannerTests`:

```swift
    func testMakePageUsesCountMatchedTemplateAndAssignsBestToSlotZero() {
        let lo = ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.2)
        let hi = ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.9)
        let mid = ScoredAsset(assetID: UUID(), captureDate: nil, score: 0.5)

        let page = AutoLayoutPlanner.makePage(from: [lo, hi, mid])

        // 3 photos → the natural 3-up template, 3 frames, all filled.
        XCTAssertEqual(page.templateID, LayoutTemplate.template(forPhotoCount: 3).id)
        XCTAssertEqual(page.frames.count, 3)
        XCTAssertEqual(page.photoCount, 3)
        // Highest score lands in slot 0 (the hero slot in every built-in layout).
        let slot0 = page.frames.first { $0.slotIndex == 0 }
        XCTAssertEqual(slot0?.assetID, hi.assetID)
    }

    func testMakePageEmptyForNoPhotos() {
        let page = AutoLayoutPlanner.makePage(from: [])
        XCTAssertEqual(page.photoCount, 0)
    }
```

- [ ] **Step 2: Run it to confirm it fails**

Run the `AutoLayoutPlannerTests` only. Expected: FAIL — `cannot find 'makePage'`.

- [ ] **Step 3: Add the implementation**

Add to `AutoLayoutPlanner`:

```swift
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
```

- [ ] **Step 4: Run the tests to confirm they pass.** Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/AutoLayoutPlanner.swift SmartFotoTests/AutoLayoutPlannerTests.swift
git commit -m "feat(ai): AutoLayoutPlanner.makePage — count-matched template, hero=best"
```

### Task C3: Plan full spreads from scenes

**Files:**
- Modify: `SmartFoto/AI/AutoLayoutPlanner.swift`
- Modify: `SmartFotoTests/AutoLayoutPlannerTests.swift`

- [ ] **Step 1: Add the failing test**

Append to `AutoLayoutPlannerTests`:

```swift
    private func scene(_ n: Int) -> [ScoredAsset] {
        (0..<n).map { ScoredAsset(assetID: UUID(), captureDate: nil, score: Double($0) / 10.0) }
    }

    func testPlanPreservesCoverAtIndexZero() {
        let cover = Spread.makeCover()
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(2)], coverSpread: cover, options: .default
        )
        XCTAssertEqual(spreads.first?.id, cover.id)
        XCTAssertTrue(spreads.first?.isCover ?? false)
    }

    func testPlanPadsToMinimumInteriorSpreads() {
        var opts = AutoLayoutOptions.default
        opts.minInteriorSpreads = 10
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(2)], coverSpread: .makeCover(), options: opts
        )
        // 1 cover + at least 10 interior.
        XCTAssertGreaterThanOrEqual(spreads.count, 11)
    }

    func testPlanKeepsScenesOnSeparateSpreads() {
        var opts = AutoLayoutOptions.default
        opts.maxPhotosPerPage = 4
        opts.minInteriorSpreads = 0
        // Two scenes of 2 photos each → two separate spreads (no scene bleed).
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(2), scene(2)], coverSpread: .makeCover(), options: opts
        )
        let interior = spreads.filter { !$0.isCover }
        XCTAssertEqual(interior.count, 2)
        XCTAssertEqual(interior[0].leftPage.photoCount, 2)
        XCTAssertEqual(interior[0].rightPage.photoCount, 0)
        XCTAssertEqual(interior[1].leftPage.photoCount, 2)
    }

    func testPlanSplitsLargeSceneAcrossSpreads() {
        var opts = AutoLayoutOptions.default
        opts.maxPhotosPerPage = 4
        opts.minInteriorSpreads = 0
        // One scene of 12 photos → pages [4,4,4] → 2 spreads (4+4, 4+blank).
        let spreads = AutoLayoutPlanner.plan(
            scenes: [scene(12)], coverSpread: .makeCover(), options: opts
        )
        let interior = spreads.filter { !$0.isCover }
        XCTAssertEqual(interior.count, 2)
        let placed = interior.reduce(0) { $0 + $1.leftPage.photoCount + $1.rightPage.photoCount }
        XCTAssertEqual(placed, 12)
    }
```

- [ ] **Step 2: Run it to confirm it fails**

Run the `AutoLayoutPlannerTests` only. Expected: FAIL — `cannot find 'plan'`.

- [ ] **Step 3: Add the implementation**

Add to `AutoLayoutPlanner`:

```swift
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

        for scene in scenes where !scene.isEmpty {
            let ranked = scene.sorted { $0.score > $1.score }
            let pageSizes = packPages(photoCount: ranked.count,
                                      maxPerPage: options.maxPhotosPerPage)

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
```

- [ ] **Step 4: Run the tests to confirm they pass.** Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/AutoLayoutPlanner.swift SmartFotoTests/AutoLayoutPlannerTests.swift
git commit -m "feat(ai): AutoLayoutPlanner.plan — scenes→spreads, cover preserved, min padding"
```

### Task C4: Open the Milestone C PR

- [ ] **Step 1: Full build + full test suite.** Expected: exit 0, `** TEST SUCCEEDED **`.
- [ ] **Step 2: Push and open PR**

```bash
git push -u origin feature/ai-layout-planner
gh pr create --title "AI layout planner: scenes → count-matched spreads" \
  --body "Pure AutoLayoutPlanner: packs scenes into balanced pages, picks count-matched LayoutTemplates, places the best-scored photo in the hero slot, preserves the cover spread, and pads to the Blurb interior-spread minimum. Fully unit-tested.

🤖 Generated with [Claude Code](https://claude.com/claude-code)"
```

---

## Milestone D — Vision analyzer + async orchestration

Now wire real on-device Vision. These are verified by building, running, and exercising the pipeline (not pure unit tests). PR: `feature/ai-vision-service`.

### Task D1: PhotoAnalyzer (Vision wrapper)

**Files:**
- Create: `SmartFoto/AI/PhotoAnalyzer.swift`

- [ ] **Step 1: Write the analyzer**

```swift
import Foundation
import CoreGraphics
import ImageIO
import Vision

/// On-device photo analysis. Turns a `CGImage` into `PhotoMetrics` (sharpness,
/// faces, saliency, megapixels) plus a `VNFeaturePrintObservation` used later
/// for duplicate detection. All requests run synchronously on the calling
/// (background) thread via a single `VNImageRequestHandler`.
struct PhotoAnalyzer {

    struct Output {
        let metrics: PhotoMetrics
        let featurePrint: VNFeaturePrintObservation?
    }

    /// Analyses a single image. `megapixels` is taken from the supplied
    /// `pixelWidth`/`pixelHeight` (the asset's true resolution), while the
    /// Vision passes and sharpness run on `cgImage`, which may be a thumbnail.
    func analyze(cgImage: CGImage, pixelWidth: Int, pixelHeight: Int) -> Output {
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])

        let faceRequest = VNDetectFaceRectanglesRequest()
        let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
        let featureRequest = VNGenerateImageFeaturePrintRequest()

        try? handler.perform([faceRequest, saliencyRequest, featureRequest])

        let faces = (faceRequest.results as? [VNFaceObservation]) ?? []
        let faceArea = faces.reduce(0.0) { $0 + Double($1.boundingBox.width * $1.boundingBox.height) }

        var saliencyCoverage = 0.0
        if let obs = saliencyRequest.results?.first as? VNSaliencyImageObservation,
           let objects = obs.salientObjects {
            saliencyCoverage = objects.reduce(0.0) {
                $0 + Double($1.boundingBox.width * $1.boundingBox.height)
            }
            saliencyCoverage = min(1.0, saliencyCoverage)
        }

        let featurePrint = featureRequest.results?.first as? VNFeaturePrintObservation

        let megapixels = Double(pixelWidth * pixelHeight) / 1_000_000.0
        let sharpness = Self.sharpness(of: cgImage)

        let metrics = PhotoMetrics(
            sharpness: sharpness,
            faceCount: faces.count,
            faceAreaFraction: min(1.0, faceArea),
            saliencyCoverage: saliencyCoverage,
            megapixels: megapixels
        )
        return Output(metrics: metrics, featurePrint: featurePrint)
    }

    /// Distance between two feature prints (smaller = more similar). Returns a
    /// large value if either is missing so missing-data items never merge.
    static func distance(_ a: VNFeaturePrintObservation?, _ b: VNFeaturePrintObservation?) -> Float {
        guard let a, let b else { return .greatestFiniteMagnitude }
        var d: Float = .greatestFiniteMagnitude
        try? a.computeDistance(&d, to: b)
        return d
    }

    /// Downsamples to a small grayscale buffer and runs `SharpnessScorer`.
    private static func sharpness(of cgImage: CGImage) -> Double {
        let side = 64
        let bytesPerRow = side
        var buffer = [UInt8](repeating: 0, count: side * side)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &buffer, width: side, height: side, bitsPerComponent: 8,
            bytesPerRow: bytesPerRow, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return 0 }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        let gray = buffer.map { Double($0) / 255.0 }
        return SharpnessScorer.normalized(gray: gray, width: side, height: side)
    }
}
```

- [ ] **Step 2: Verify it compiles**

Run the whole-module compile command. Expected: exit 0.

- [ ] **Step 3: Commit**

```bash
git add SmartFoto/AI/PhotoAnalyzer.swift
git commit -m "feat(ai): add PhotoAnalyzer Vision wrapper (faces, saliency, sharpness, feature print)"
```

### Task D2: AutoBuildService orchestrator

**Files:**
- Create: `SmartFoto/AI/AutoBuildService.swift`

- [ ] **Step 1: Write the service**

```swift
import Foundation
import AppKit
import Vision

/// The result of an auto-build run, presented to the user for review before it
/// is applied to the document.
struct AutoBuildSuggestion {
    /// The full spread list (cover at index 0) the planner produced.
    let plannedSpreads: [Spread]
    /// Asset IDs kept and placed, in placement order.
    let selected: [UUID]
    /// Photos excluded, with a human-readable reason.
    let dropped: [(assetID: UUID, reason: String)]
}

/// Orchestrates the on-device auto-build pipeline: load thumbnails → analyze
/// (Vision, off-main) → de-duplicate → score → cluster chronologically → plan
/// spreads. Marshals only the final value-type result back to the main actor.
@MainActor
final class AutoBuildService {

    private let analyzer = PhotoAnalyzer()

    /// Runs the full pipeline for `document` and returns a reviewable suggestion.
    /// Heavy work runs off the main thread; `BookProject`/`Asset`/`Data` are all
    /// value types, so the snapshot is safe to hand to the background task.
    func buildSuggestion(
        for document: SmartFotoDocument,
        options: AutoLayoutOptions = .default
    ) async -> AutoBuildSuggestion {
        let assets = document.project.assets
        let thumbs = document.pendingThumbnailData
        let coverSpread = document.project.spreads.first { $0.isCover } ?? .makeCover()

        return await Task.detached(priority: .userInitiated) {
            Self.runPipeline(assets: assets, thumbnails: thumbs,
                             coverSpread: coverSpread, options: options,
                             analyzer: PhotoAnalyzer())
        }.value
    }

    /// Pure-ish pipeline body (no main-actor state). `nonisolated static` so it
    /// can run on the detached task.
    nonisolated private static func runPipeline(
        assets: [Asset],
        thumbnails: [String: Data],
        coverSpread: Spread,
        options: AutoLayoutOptions,
        analyzer: PhotoAnalyzer
    ) -> AutoBuildSuggestion {
        // 1. Analyze each asset that has a usable thumbnail.
        struct Analyzed {
            let asset: Asset
            let score: Double
            let featurePrint: VNFeaturePrintObservation?
        }
        var analyzed: [Analyzed] = []
        for asset in assets {
            guard let data = thumbnails[asset.thumbnailRelativePath],
                  let cg = Self.cgImage(from: data) else { continue }
            let out = analyzer.analyze(cgImage: cg,
                                       pixelWidth: asset.pixelWidth,
                                       pixelHeight: asset.pixelHeight)
            analyzed.append(Analyzed(asset: asset,
                                     score: PhotoScoring.composite(out.metrics),
                                     featurePrint: out.featurePrint))
        }

        var dropped: [(assetID: UUID, reason: String)] = []

        // 2. De-duplicate (keep best per burst).
        let dedupe = DuplicateGrouper.dedupe(
            count: analyzed.count,
            score: { analyzed[$0].score },
            distance: { PhotoAnalyzer.distance(analyzed[$0].featurePrint, analyzed[$1].featurePrint) },
            threshold: options.duplicateDistanceThreshold
        )
        for d in dedupe.dropped {
            dropped.append((analyzed[d.index].asset.id, "Duplicate of a better shot"))
        }

        // 3. Quality gate on the kept set.
        var keepers: [Analyzed] = []
        for idx in dedupe.kept {
            let a = analyzed[idx]
            if a.score < options.minQualityScore {
                dropped.append((a.asset.id, String(format: "Low quality (%.0f%%)", a.score * 100)))
            } else {
                keepers.append(a)
            }
        }

        // 4. To ScoredAsset → chronological scenes → planned spreads.
        let scored = keepers.map {
            ScoredAsset(assetID: $0.asset.id, captureDate: $0.asset.captureDate, score: $0.score)
        }
        let scenes = ChronologicalGrouper.cluster(scored, gapSeconds: options.sceneGapSeconds)
        let spreads = AutoLayoutPlanner.plan(scenes: scenes, coverSpread: coverSpread, options: options)

        // Placement order = order they appear in the planned spreads.
        var selected: [UUID] = []
        for spread in spreads where !spread.isCover {
            for page in [spread.leftPage, spread.rightPage] {
                for frame in page.frames { if let id = frame.assetID { selected.append(id) } }
            }
        }

        return AutoBuildSuggestion(plannedSpreads: spreads, selected: selected, dropped: dropped)
    }

    nonisolated private static func cgImage(from data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}
```

- [ ] **Step 2: Verify it compiles**

Run the whole-module compile command. Expected: exit 0. If `CGImageSourceCreateWithData` is unresolved, add `import ImageIO` at the top.

- [ ] **Step 3: Commit**

```bash
git add SmartFoto/AI/AutoBuildService.swift
git commit -m "feat(ai): add AutoBuildService orchestrator (analyze→dedup→score→cluster→plan)"
```

### Task D3: Open the Milestone D PR

- [ ] **Step 1: Full build + full test suite.** Expected: exit 0, `** TEST SUCCEEDED **` (no new unit tests here; the existing suite must still pass).
- [ ] **Step 2: Push and open PR**

```bash
git push -u origin feature/ai-vision-service
gh pr create --title "AI Vision analyzer + async AutoBuildService" \
  --body "On-device Vision analysis (faces, saliency, sharpness, feature prints) and an async @MainActor AutoBuildService that runs the full analyze→dedup→score→cluster→plan pipeline off the main thread and returns a reviewable AutoBuildSuggestion.

🤖 Generated with [Claude Code](https://claude.com/claude-code)"
```

---

## Milestone E — UI: Auto Build button + review sheet + apply

Wire the pipeline into the editor. PR: `feature/ai-auto-build-ui`.

### Task E1: AutoBuildSuggestionView (review sheet)

**Files:**
- Create: `SmartFoto/Views/AutoBuildSuggestionView.swift`

- [ ] **Step 1: Write the view**

```swift
import SwiftUI

/// Reviewable summary of an auto-build run. Lists how many photos were kept and
/// dropped (with reasons + thumbnails) and how many spreads will be generated,
/// then lets the user apply or cancel. Mirrors the structure of `SoftProofView`.
struct AutoBuildSuggestionView: View {

    let suggestion: AutoBuildSuggestion
    @Binding var document: SmartFotoDocument
    let onApply: () -> Void
    let onCancel: () -> Void

    private var interiorSpreadCount: Int {
        suggestion.plannedSpreads.filter { !$0.isCover }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Auto Build", systemImage: "sparkles")
                    .font(.headline)
                Spacer()
            }
            .padding(12)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summary

                    if !suggestion.dropped.isEmpty {
                        Text("Skipped \(suggestion.dropped.count) photo\(suggestion.dropped.count == 1 ? "" : "s")")
                            .font(.subheadline.bold())
                        ForEach(suggestion.dropped, id: \.assetID) { item in
                            droppedRow(assetID: item.assetID, reason: item.reason)
                        }
                    }
                }
                .padding(12)
            }

            Divider()
            HStack {
                Button("Cancel", role: .cancel) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Build Book") { onApply() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(12)
        }
        .frame(width: 460, height: 520)
    }

    private var summary: some View {
        HStack(spacing: 24) {
            stat(value: "\(suggestion.selected.count)", label: "Photos placed")
            stat(value: "\(interiorSpreadCount)", label: "Spreads")
            stat(value: "\(suggestion.dropped.count)", label: "Skipped")
        }
    }

    private func stat(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.bold())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func droppedRow(assetID: UUID, reason: String) -> some View {
        HStack(spacing: 10) {
            thumbnail(for: assetID)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 2) {
                Text(fileName(for: assetID)).font(.caption).lineLimit(1)
                Text(reason).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private func thumbnail(for assetID: UUID) -> some View {
        if let asset = document.project.assets.first(where: { $0.id == assetID }),
           let data = document.pendingThumbnailData[asset.thumbnailRelativePath],
           let img = NSImage(data: data) {
            Image(nsImage: img).resizable().scaledToFill()
        } else {
            Rectangle().fill(Color.secondary.opacity(0.2))
        }
    }

    private func fileName(for assetID: UUID) -> String {
        document.project.assets.first(where: { $0.id == assetID })?.originalFileName ?? "Photo"
    }
}
```

- [ ] **Step 2: Verify it compiles.** Run the whole-module compile. Expected: exit 0.

- [ ] **Step 3: Commit**

```bash
git add SmartFoto/Views/AutoBuildSuggestionView.swift
git commit -m "feat(ai): add AutoBuildSuggestionView review sheet"
```

### Task E2: Toolbar button + sheet + apply in ProjectWindow

**Files:**
- Modify: `SmartFoto/Views/ProjectWindow.swift`

First read the current toolbar and `@State` block to place the additions precisely:

```bash
grep -n "@State\|ToolbarItem\|.toolbar\|Soft Proof\|func showSoftProof\|.sheet" SmartFoto/Views/ProjectWindow.swift
```

- [ ] **Step 1: Add state**

Add alongside the existing export/soft-proof `@State` properties (near the top of the `ProjectWindow` struct body):

```swift
    @State private var isAutoBuilding = false
    @State private var autoBuildSuggestion: AutoBuildSuggestion?
    private let autoBuildService = AutoBuildService()
```

- [ ] **Step 2: Add the toolbar button**

Add a `ToolbarItem` immediately before the existing "Soft Proof" toolbar button (match its surrounding `ToolbarItem` style):

```swift
            ToolbarItem(placement: .primaryAction) {
                Button {
                    runAutoBuild()
                } label: {
                    Label("Auto Build", systemImage: "sparkles")
                }
                .help("Rank photos and generate spreads automatically")
                .disabled(isAutoBuilding || document.project.assets.isEmpty)
            }
```

- [ ] **Step 3: Add the run + apply methods**

Add to the `ProjectWindow` methods section:

```swift
    /// Kicks off the on-device auto-build pipeline and shows the review sheet.
    private func runAutoBuild() {
        isAutoBuilding = true
        Task {
            let suggestion = await autoBuildService.buildSuggestion(for: document)
            await MainActor.run {
                autoBuildSuggestion = suggestion
                isAutoBuilding = false
            }
        }
    }

    /// Replaces the document's spreads with the planned ones (cover preserved by
    /// the planner) and dismisses the review sheet.
    private func applyAutoBuild(_ suggestion: AutoBuildSuggestion) {
        document.project.spreads = suggestion.plannedSpreads
        autoBuildSuggestion = nil
    }
```

- [ ] **Step 4: Present the sheet**

Add a `.sheet(item:)` modifier next to the existing export/soft-proof sheets. Because `AutoBuildSuggestion` isn't `Identifiable`, drive it from a bool + optional, or make it conform. Use the optional-binding form:

```swift
        .sheet(isPresented: Binding(
            get: { autoBuildSuggestion != nil },
            set: { if !$0 { autoBuildSuggestion = nil } }
        )) {
            if let suggestion = autoBuildSuggestion {
                AutoBuildSuggestionView(
                    suggestion: suggestion,
                    document: $document,
                    onApply: { applyAutoBuild(suggestion) },
                    onCancel: { autoBuildSuggestion = nil }
                )
            }
        }
```

- [ ] **Step 5: Optional progress affordance**

If `isAutoBuilding` should show feedback, add a `.overlay` on the canvas content shown when `isAutoBuilding` is true (a centered `ProgressView("Analyzing photos…")`). Keep it minimal — analysis of a few hundred thumbnails is fast.

```swift
        .overlay {
            if isAutoBuilding {
                ProgressView("Analyzing photos…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
```

- [ ] **Step 6: Verify it compiles.** Run the whole-module compile. Expected: exit 0.

- [ ] **Step 7: Commit**

```bash
git add SmartFoto/Views/ProjectWindow.swift
git commit -m "feat(ai): wire Auto Build toolbar button, review sheet, and apply"
```

### Task E3: Manual end-to-end verification

- [ ] **Step 1: Build, sign, run**

```bash
swiftc -sdk $(xcrun --sdk macosx --show-sdk-path) -target arm64-apple-macos14.0 \
  $(find SmartFoto -name '*.swift') -o /tmp/SmartFoto.app/Contents/MacOS/SmartFoto
codesign --force --deep --sign - /tmp/SmartFoto.app
nohup /tmp/SmartFoto.app/Contents/MacOS/SmartFoto > /tmp/smartfoto.log 2>&1 &
```

- [ ] **Step 2: Verify the flow**

Import a folder of varied photos (some bursts, some blurry, mixed dates). Click **Auto Build** (sparkles) in the toolbar. Confirm:
- The review sheet shows "Photos placed", "Spreads", "Skipped" counts.
- Burst/near-duplicate shots appear under "Skipped" as "Duplicate of a better shot".
- Clicking **Build Book** replaces the interior spreads; the cover spread is untouched; the filmstrip shows the new spreads with the best photo in each page's hero slot.
- Clicking **Cancel** leaves the document unchanged.
- The button is disabled with zero imported photos.

Screenshot the review sheet and a generated spread (use `screencapture -x -R<x,y,w,h>` per the established loop). The toolbar button is reachable via System Events accessibility for capture.

- [ ] **Step 3: Open the Milestone E PR**

```bash
git push -u origin feature/ai-auto-build-ui
gh pr create --title "AI Auto Build: toolbar action, review sheet, apply" \
  --body "Adds the Auto Build toolbar button that runs the on-device pipeline, a reviewable suggestion sheet (kept/skipped counts + reasons with thumbnails), and applies the planned spreads on confirm (cover preserved). Manually verified end-to-end.

🤖 Generated with [Claude Code](https://claude.com/claude-code)"
```

---

## Reused (do not re-implement)

- `LayoutTemplate.template(forPhotoCount:)`, `template.reflowedFrames(from:)`, `Page.makeBlank(templateID:)`, `Page.applyTemplate`, `Page.photoCount` — template selection + frame building.
- `Spread.makeCover()`, `Spread.makeBlank()`, `BookProject` mutability — spread construction.
- `document.pendingThumbnailData` / `pendingAssetData`, `AssetImageProvider` — image bytes.
- `Asset.captureDate`, `Asset.pixelWidth/pixelHeight`, `Asset.thumbnailRelativePath` — metadata.
- `PhotoTransform.identity` — aspect-fill baseline for placed photos.
- Async-off-main + sheet patterns from `performExport`/`SoftProofView`/`ExportProgressView` — UI plumbing.

## Self-Review

- **Spec coverage:** (1) Apple Vision on-device → PhotoAnalyzer (faces/saliency/feature print) + SharpnessScorer + PhotoScoring (D1, A2, A3). (2) Generate fresh spreads → AutoLayoutPlanner.plan replaces interior, preserves cover (C3, E2 apply). (3) Reviewable step → AutoBuildSuggestionView + sheet (E1, E2). (4) Chronological → ChronologicalGrouper feeds the planner (B1, D2). De-dup → DuplicateGrouper (B2). All four decisions are covered.
- **Placeholder scan:** every code step shows full code; commands list expected output; no "TBD"/"add error handling"-style gaps. E2 Step 1/2 reference existing `@State`/toolbar blocks (read via the grep step) rather than reproducing unrelated code.
- **Type consistency:** `ScoredAsset(assetID:captureDate:score:)`, `PhotoMetrics` fields, `AutoLayoutOptions` fields, `DuplicateGrouper.Result{kept,dropped}` with `Dropped{index,keptRepresentative}`, `AutoBuildSuggestion{plannedSpreads,selected,dropped}`, and method names (`packPages`, `makePage`, `plan`, `composite`, `cluster`, `dedupe`, `normalized`, `laplacianVariance`, `analyze`, `distance`, `buildSuggestion`) are used identically across tasks and tests.

## Suggested order / merges

A → B → C → D → E, each its own PR to `main` (branch from main, commit, push, `gh pr create`, `gh pr merge --merge`, then `git checkout main && git fetch origin -q && git merge --ff-only origin/main`, delete the branch). A/B/C are pure and could ship together; D and E depend on C and on each other respectively.
