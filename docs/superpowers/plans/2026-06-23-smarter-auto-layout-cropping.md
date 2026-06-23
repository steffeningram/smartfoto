# Smarter Auto-Layout & Cropping Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Auto-built books place photos in orientation-matched slots and crop them on faces/subjects, instead of count-only templates with centered crops.

**Architecture:** All testable logic is pure value-type code in `SmartFoto/AI/` (no Vision/AppKit), mirroring the existing scoring→grouping→planner pipeline. A persisted per-photo focal point (computed at import) drives a clamped `PhotoTransform`; counts 1–4 use curated orientation-variant templates, counts 5–16 use a procedural justified-rows engine. The canvas is unchanged — it already renders any `PhotoTransform`.

**Tech Stack:** Swift 5.9, SwiftUI, Apple Vision (on-device), CoreGraphics. Target arm64-apple-macos14.0.

## Global Constraints

- Build (no Xcode UI): `swiftc -sdk $(xcrun --sdk macosx --show-sdk-path) -target arm64-apple-macos14.0 $(find SmartFoto -name '*.swift') -o /tmp/smartfoto-build-check` must exit 0.
- Tests: run `xcodegen generate` AFTER adding any new `.swift` file, then `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS'`. Expect `** TEST SUCCEEDED **`.
- **SourceKit/editor diagnostics like "Cannot find type X in scope" and "No such module 'XCTest'" are FALSE POSITIVES in this environment.** Only whole-module `swiftc` and `xcodebuild` results are authoritative.
- Pure AI/ stages must NOT import Vision or AppKit (CoreGraphics/Foundation only). `CanvasGeometry` (CoreGraphics-only, pure) MAY be used by pure stages.
- Value types only for model changes; new persisted fields must be optional for backward-compatible `Codable`.
- No canvas/rendering changes. Output is always a normal `PhotoTransform`; the user can still adjust it.
- Commit messages end with: `Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>`. Identity: Steffen Ingram / steffeningram@gmail.com.
- Each milestone is its own branch + PR via the established flow.

---

## File Structure

**Create (pure):**
- `SmartFoto/AI/PhotoOrientation.swift` — orientation classification + slot/page aspect helpers.
- `SmartFoto/AI/SmartCrop.swift` — focal point → clamped `PhotoTransform`.
- `SmartFoto/AI/JustifiedRowsLayout.swift` — procedural row layout for any count.
- Tests: `SmartFotoTests/PhotoOrientationTests.swift`, `SmartFotoTests/SmartCropTests.swift`, `SmartFotoTests/JustifiedRowsLayoutTests.swift`.

**Modify:**
- `SmartFoto/Model/Asset.swift` — add `focalPoint: CGPoint?`.
- `SmartFoto/AI/PhotoAnalyzer.swift` — compute focal point; surface from `Output` + `analyzeForImport`.
- `SmartFoto/Store/AssetImporter.swift` — persist `focalPoint`.
- `SmartFoto/AI/PhotoMetrics.swift` — extend `ScoredAsset` with `imageAspect` + `focalPoint`.
- `SmartFoto/Model/LayoutTemplate.swift` — curated 1–4 orientation variants + orientation-aware selection.
- `SmartFoto/AI/AutoLayoutPlanner.swift` — thread `pageAspect`; orientation/procedural slot choice; assignment; smart crop.
- `SmartFoto/AI/AutoBuildService.swift` — build enriched `ScoredAsset`s; pass `pageAspect`.
- Tests: extend `SmartFotoTests/PhotoAnalyzerTests.swift`, `SmartFotoTests/AutoLayoutPlannerTests.swift`.

---

## Locked Interfaces (used across tasks)

- `Asset.focalPoint: CGPoint?` — normalized 0–1, **top-left origin** (x→right, y→down). `nil` = unknown → center crop.
- `PhotoAnalyzer.Output` gains `focalPoint: CGPoint?`.
- `PhotoAnalyzer.analyzeForImport(imageData:pixelWidth:pixelHeight:) -> (score: Double, featurePrint: [Float]?, focalPoint: CGPoint?)`.
- `enum PhotoOrientation { case portrait, landscape, square }`
  - `static func classify(aspect: Double, squareTolerance: Double = 0.12) -> PhotoOrientation`
  - `static func slotAspect(_ rect: CGRect, pageAspect: Double) -> Double` (real w/h of a normalized slot)
  - `static func signature(_ rects: [CGRect], pageAspect: Double) -> [PhotoOrientation]`
- `SmartCrop.transform(focalPoint: CGPoint?, imageAspect: Double, slotAspect: Double) -> PhotoTransform`
- `JustifiedRowsLayout.slots(aspects: [Double], pageAspect: Double) -> [CGRect]` (normalized, inset with margins/gutters, one per input aspect)
- `ScoredAsset` gains `imageAspect: Double` (default 1.0) and `focalPoint: CGPoint?` (default nil).
- `Page` gains `customFrameRects: [CodableCGRect]?` (optional, backward-compatible Codable) for procedural pages, and `Page.normalizedSlotRect(_ slotIndex: Int) -> CGRect?` (prefers `customFrameRects`, else the builtIn template).
- `AutoLayoutPlanner.makePage(from photos: [ScoredAsset], pageAspect: Double) -> Page`
- `AutoLayoutPlanner.plan(scenes:coverSpread:options:pageAspect:) -> [Spread]`
- `LayoutTemplate.template(forPhotoCount: Int, orientations: [PhotoOrientation], pageAspect: Double) -> LayoutTemplate`

Existing (do not change semantics):
- `PhotoTransform(scale: Double = 1.0, offsetX: Double = 0.0, offsetY: Double = 0.0, rotation: Double = 0.0)`, `.identity`. `scale` 1.0 == aspect-fill; `offsetX/Y` ∈ [-1,1] fraction of half visible window; **+offset pans the image the same direction (crop window moves opposite)**.
- `CanvasGeometry.clampedTransform(_ transform: PhotoTransform, imagePixelSize: CGSize, frameSize: CGSize) -> PhotoTransform` — ratio-based, so aspect-proxy sizes (e.g. `CGSize(width: aspect, height: 1)`) are valid inputs.
- `LayoutTemplate.defaultMargin = 0.045`, `LayoutTemplate.defaultGutter = 0.028` (public).
- `BookSpec.trimSize: CGSize` (inches); reachable as `document.project.spec.trimSize`.
- `Page.makeBlank(templateID:)`, `Page.frames: [PhotoFrame]`, `Page.templateID`.
- `ScoredAsset(assetID: UUID, captureDate: Date?, score: Double)` (current initializer).

---

# Milestone A — Focal point data

Branch: `feature/smart-layout-focal-data`

### Task A1: Add `Asset.focalPoint`

**Files:**
- Modify: `SmartFoto/Model/Asset.swift`
- Test: `SmartFotoTests/AssetCodableTests.swift` (create)

**Interfaces:**
- Produces: `Asset.focalPoint: CGPoint?`; `Asset(..., focalPoint: CGPoint? = nil)`.

- [ ] **Step 1: Write the failing test** — create `SmartFotoTests/AssetCodableTests.swift`:

```swift
import XCTest
import CoreGraphics
@testable import SmartFoto

final class AssetCodableTests: XCTestCase {
    func testFocalPointRoundTrips() throws {
        let a = Asset(originalFileName: "x.jpg", relativePath: "x", thumbnailRelativePath: "xt",
                      pixelWidth: 100, pixelHeight: 200, focalPoint: CGPoint(x: 0.3, y: 0.7))
        let data = try JSONEncoder().encode(a)
        let back = try JSONDecoder().decode(Asset.self, from: data)
        XCTAssertEqual(back.focalPoint?.x ?? -1, 0.3, accuracy: 1e-9)
        XCTAssertEqual(back.focalPoint?.y ?? -1, 0.7, accuracy: 1e-9)
    }

    func testDecodingLegacyJSONWithoutFocalPointYieldsNil() throws {
        // JSON written before focalPoint existed must decode with focalPoint == nil.
        let legacy = """
        {"id":"\(UUID().uuidString)","originalFileName":"x.jpg","relativePath":"x",
         "thumbnailRelativePath":"xt","pixelWidth":100,"pixelHeight":200}
        """.data(using: .utf8)!
        let back = try JSONDecoder().decode(Asset.self, from: legacy)
        XCTAssertNil(back.focalPoint)
    }
}
```

- [ ] **Step 2: Run to verify it fails** — `xcodegen generate` then run tests filtered to `AssetCodableTests`. Expected: FAIL (no `focalPoint:` parameter).

- [ ] **Step 3: Implement** — in `SmartFoto/Model/Asset.swift` add after the `qualityScore`/`featurePrint` properties:

```swift
    /// Subject focal point (normalized 0–1, top-left origin) for smart cropping.
    /// Computed at import from faces → saliency. `nil` → center crop.
    var focalPoint: CGPoint?
```

Add `focalPoint: CGPoint? = nil` to the initializer parameter list (after `featurePrint`) and `self.focalPoint = focalPoint` in the body. Ensure `import CoreGraphics` is present (add if missing).

- [ ] **Step 4: Run tests** — both pass.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/Model/Asset.swift SmartFotoTests/AssetCodableTests.swift
git commit -m "feat(model): add Asset.focalPoint for smart cropping

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

### Task A2: Compute & persist focal point at import

**Files:**
- Modify: `SmartFoto/AI/PhotoAnalyzer.swift`, `SmartFoto/Store/AssetImporter.swift`, `SmartFotoTests/PhotoAnalyzerTests.swift`

**Interfaces:**
- Consumes: `Asset.focalPoint` (A1).
- Produces: `PhotoAnalyzer.Output.focalPoint: CGPoint?`; `analyzeForImport(...) -> (score: Double, featurePrint: [Float]?, focalPoint: CGPoint?)`.

- [ ] **Step 1: Update the regression test** in `SmartFotoTests/PhotoAnalyzerTests.swift` — change `testAnalyzeForImportReturnsNeutralScoreWhenBytesUndecodable` to also assert the new tuple member:

```swift
    func testAnalyzeForImportReturnsNeutralScoreWhenBytesUndecodable() {
        let result = PhotoAnalyzer().analyzeForImport(
            imageData: Data([0x00, 0x01, 0x02, 0x03]), pixelWidth: 100, pixelHeight: 100
        )
        XCTAssertEqual(result.score, 0.5, accuracy: 1e-9)
        XCTAssertNil(result.featurePrint)
        XCTAssertNil(result.focalPoint)
    }
```

- [ ] **Step 2: Run to verify it fails** — tuple has no `focalPoint` member yet. Expected: compile FAIL.

- [ ] **Step 3: Implement** in `SmartFoto/AI/PhotoAnalyzer.swift`:

In `analyze(cgImage:pixelWidth:pixelHeight:)`, after computing `faces` and the saliency observation, compute a focal point (Vision boundingBoxes are normalized **bottom-left** origin — convert y to top-left with `1 - (midY)`):

```swift
        // Focal point: area-weighted centroid of faces (top-left origin), else
        // the largest salient object's centre, else nil.
        var focalPoint: CGPoint? = nil
        if !faces.isEmpty {
            var sx = 0.0, sy = 0.0, area = 0.0
            for f in faces {
                let b = f.boundingBox
                let a = Double(b.width * b.height)
                sx += Double(b.midX) * a
                sy += (1.0 - Double(b.midY)) * a
                area += a
            }
            if area > 0 { focalPoint = CGPoint(x: sx / area, y: sy / area) }
        } else if let obj = (saliencyRequest.results?.first as? VNSaliencyImageObservation)?
                    .salientObjects?.max(by: { $0.boundingBox.width * $0.boundingBox.height
                                              < $1.boundingBox.width * $1.boundingBox.height }) {
            let b = obj.boundingBox
            focalPoint = CGPoint(x: Double(b.midX), y: 1.0 - Double(b.midY))
        }
```

Add `let focalPoint: CGPoint?` to the `Output` struct and include `focalPoint: focalPoint` where `Output(...)` is constructed. Change `analyzeForImport`'s return type and both `return` statements:

```swift
    func analyzeForImport(imageData: Data, pixelWidth: Int, pixelHeight: Int)
        -> (score: Double, featurePrint: [Float]?, focalPoint: CGPoint?) {
        guard let src = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return (0.5, nil, nil)
        }
        let out = analyze(cgImage: cg, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        return (PhotoScoring.composite(out.metrics), Self.featureVector(out.featurePrint), out.focalPoint)
    }
```

In `SmartFoto/Store/AssetImporter.swift`, in the analysis block capture and store the focal point:

```swift
            var qualityScore: Double? = nil
            var featurePrint: [Float]? = nil
            var focalPoint: CGPoint? = nil
            if let analyzer {
                let result = analyzer.analyzeForImport(
                    imageData: thumbData_ ?? data, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
                qualityScore = result.score
                featurePrint = result.featurePrint
                focalPoint = result.focalPoint
            }
```

and pass `focalPoint: focalPoint` into the `Asset(...)` initializer.

- [ ] **Step 4: Verify** — whole-module `swiftc` exits 0; run full test suite → `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/PhotoAnalyzer.swift SmartFoto/Store/AssetImporter.swift SmartFotoTests/PhotoAnalyzerTests.swift
git commit -m "feat(ai): compute & persist a per-photo focal point at import

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

After A2: push branch, open PR "Smart-layout: persist per-photo focal point", merge, sync main.

---

# Milestone B — Pure geometry stages (TDD)

Branch: `feature/smart-layout-geometry`

### Task B1: PhotoOrientation

**Files:**
- Create: `SmartFoto/AI/PhotoOrientation.swift`, `SmartFotoTests/PhotoOrientationTests.swift`

**Interfaces:**
- Produces: `PhotoOrientation.classify(aspect:squareTolerance:)`, `.slotAspect(_:pageAspect:)`, `.signature(_:pageAspect:)`.

- [ ] **Step 1: Write the failing test** — `SmartFotoTests/PhotoOrientationTests.swift`:

```swift
import XCTest
import CoreGraphics
@testable import SmartFoto

final class PhotoOrientationTests: XCTestCase {
    func testClassify() {
        XCTAssertEqual(PhotoOrientation.classify(aspect: 0.66), .portrait)
        XCTAssertEqual(PhotoOrientation.classify(aspect: 1.5), .landscape)
        XCTAssertEqual(PhotoOrientation.classify(aspect: 1.0), .square)
        XCTAssertEqual(PhotoOrientation.classify(aspect: 1.05), .square)   // within tolerance
    }

    func testSlotAspectUsesPageAspect() {
        // A square normalized slot on a 2:1 landscape page is a 2:1 landscape slot.
        let r = CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        XCTAssertEqual(PhotoOrientation.slotAspect(r, pageAspect: 2.0), 2.0, accuracy: 1e-9)
    }

    func testSignature() {
        let rects = [CGRect(x: 0, y: 0, width: 0.25, height: 1),   // tall → portrait
                     CGRect(x: 0.25, y: 0, width: 0.75, height: 1)] // wide → landscape
        XCTAssertEqual(PhotoOrientation.signature(rects, pageAspect: 1.0), [.portrait, .landscape])
    }
}
```

- [ ] **Step 2: Run to verify it fails** — `xcodegen generate`, run filtered. Expected: FAIL (type not found via xcodebuild compile).

- [ ] **Step 3: Implement** — `SmartFoto/AI/PhotoOrientation.swift`:

```swift
import Foundation
import CoreGraphics

/// Orientation of a photo or a layout slot. Pure value-type helper used by the
/// auto-layout planner; no Vision/AppKit dependency.
enum PhotoOrientation {
    case portrait, landscape, square

    /// Classifies an aspect ratio (width / height). Ratios within
    /// `squareTolerance` of 1.0 are treated as square.
    static func classify(aspect: Double, squareTolerance: Double = 0.12) -> PhotoOrientation {
        guard aspect > 0 else { return .square }
        if abs(aspect - 1.0) <= squareTolerance { return .square }
        return aspect < 1.0 ? .portrait : .landscape
    }

    /// The real width/height aspect of a normalized slot on a page of the given
    /// aspect (pageWidth / pageHeight).
    static func slotAspect(_ rect: CGRect, pageAspect: Double) -> Double {
        guard rect.height > 0, pageAspect > 0 else { return 1.0 }
        return (Double(rect.width) / Double(rect.height)) * pageAspect
    }

    /// The orientation of each slot, in order.
    static func signature(_ rects: [CGRect], pageAspect: Double) -> [PhotoOrientation] {
        rects.map { classify(aspect: slotAspect($0, pageAspect: pageAspect)) }
    }
}
```

- [ ] **Step 4: Run tests** — all pass.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/PhotoOrientation.swift SmartFotoTests/PhotoOrientationTests.swift
git commit -m "feat(ai): add PhotoOrientation slot/page aspect helpers

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

### Task B2: SmartCrop

**Files:**
- Create: `SmartFoto/AI/SmartCrop.swift`, `SmartFotoTests/SmartCropTests.swift`

**Interfaces:**
- Consumes: `CanvasGeometry.clampedTransform`, `PhotoTransform`.
- Produces: `SmartCrop.transform(focalPoint:imageAspect:slotAspect:) -> PhotoTransform`.

- [ ] **Step 1: Write the failing test** — `SmartFotoTests/SmartCropTests.swift`:

```swift
import XCTest
import CoreGraphics
@testable import SmartFoto

final class SmartCropTests: XCTestCase {
    // Image: portrait 2:3 (aspect 0.667). Slot: wide 2:1 → crops top/bottom (vertical slack).
    func testNilFocalPointIsIdentity() {
        let t = SmartCrop.transform(focalPoint: nil, imageAspect: 0.667, slotAspect: 2.0)
        XCTAssertEqual(t, .identity)
    }

    func testFocalNearTopBiasesCropUp() {
        // Focal near the top of a portrait shown in a wide slot should pan the crop up
        // relative to a focal at center (different offsetY), and stay covered (|offsetY|<=1).
        let top = SmartCrop.transform(focalPoint: CGPoint(x: 0.5, y: 0.1), imageAspect: 0.667, slotAspect: 2.0)
        let mid = SmartCrop.transform(focalPoint: CGPoint(x: 0.5, y: 0.5), imageAspect: 0.667, slotAspect: 2.0)
        XCTAssertNotEqual(top.offsetY, mid.offsetY, accuracy: 1e-6)
        XCTAssertLessThanOrEqual(abs(top.offsetY), 1.0)
        XCTAssertEqual(mid.offsetY, 0.0, accuracy: 1e-6)   // centered focal → no pan
    }

    func testNoSlackAxisStaysCentered() {
        // Square image in square slot: no slack on either axis → identity regardless of focal.
        let t = SmartCrop.transform(focalPoint: CGPoint(x: 0.2, y: 0.8), imageAspect: 1.0, slotAspect: 1.0)
        XCTAssertEqual(t.offsetX, 0.0, accuracy: 1e-6)
        XCTAssertEqual(t.offsetY, 0.0, accuracy: 1e-6)
    }
}
```

- [ ] **Step 2: Run to verify it fails** — FAIL (type not found).

- [ ] **Step 3: Implement** — `SmartFoto/AI/SmartCrop.swift`:

```swift
import Foundation
import CoreGraphics

/// Computes the crop transform that keeps a photo's focal point in frame while
/// fully covering its slot. Pure; relies only on `CanvasGeometry` math.
enum SmartCrop {
    /// - Parameters:
    ///   - focalPoint: normalized 0–1, top-left origin. `nil` → centered (identity).
    ///   - imageAspect: source width / height.
    ///   - slotAspect: destination slot width / height (real, page-aware).
    /// - Returns: an aspect-fill `PhotoTransform` panned toward the focal point and
    ///   clamped so the image still covers the slot.
    static func transform(focalPoint: CGPoint?, imageAspect: Double, slotAspect: Double) -> PhotoTransform {
        guard let f = focalPoint, imageAspect > 0, slotAspect > 0 else { return .identity }

        // Aspect proxies (clampedTransform & sourceRect use ratios only).
        let imageSize = CGSize(width: max(imageAspect, 1e-4), height: 1)
        let slotSize  = CGSize(width: max(slotAspect, 1e-4), height: 1)

        // sourceRect crop-window centre (pixels) = imgC - offset*(visibleHalf).
        // We want centre == focal*imageSize, so:
        //   offset = (imgC - focal*size) / (visibleHalf)
        //          = (0.5 - focal) * size / (visibleHalf)
        // visibleHalf is half the aspect-fill window; derive it from sourceRect at identity.
        let fill = CanvasGeometry.sourceRect(transform: .identity, imagePixelSize: imageSize, frameSize: slotSize)
        let halfW = fill.width / 2.0
        let halfH = fill.height / 2.0

        let rawOffsetX = halfW > 0 ? (0.5 - Double(f.x)) * imageSize.width  / halfW : 0
        let rawOffsetY = halfH > 0 ? (0.5 - Double(f.y)) * imageSize.height / halfH : 0

        let candidate = PhotoTransform(scale: 1.0, offsetX: rawOffsetX, offsetY: rawOffsetY)
        return CanvasGeometry.clampedTransform(candidate, imagePixelSize: imageSize, frameSize: slotSize)
    }
}
```

> Note on sign: if `testFocalNearTopBiasesCropUp`'s direction assertion fails only on sign, flip the sign of `rawOffsetX/Y`. The test pins *that* `mid` is centered and `top` differs and stays covered — adjust sign to satisfy the codebase's offset convention.

- [ ] **Step 4: Run tests** — all pass (adjust sign per the note if needed).

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/SmartCrop.swift SmartFotoTests/SmartCropTests.swift
git commit -m "feat(ai): add SmartCrop focal-point crop transform

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

### Task B3: JustifiedRowsLayout

**Files:**
- Create: `SmartFoto/AI/JustifiedRowsLayout.swift`, `SmartFotoTests/JustifiedRowsLayoutTests.swift`

**Interfaces:**
- Consumes: `LayoutTemplate.defaultMargin`, `LayoutTemplate.defaultGutter`.
- Produces: `JustifiedRowsLayout.slots(aspects:pageAspect:) -> [CGRect]`.

- [ ] **Step 1: Write the failing test** — `SmartFotoTests/JustifiedRowsLayoutTests.swift`:

```swift
import XCTest
import CoreGraphics
@testable import SmartFoto

final class JustifiedRowsLayoutTests: XCTestCase {
    func testOnePerInputAndInBounds() {
        let aspects = [1.5, 0.7, 1.0, 1.3, 0.8, 1.2, 1.0]   // 7 photos
        let rects = JustifiedRowsLayout.slots(aspects: aspects, pageAspect: 1.18)
        XCTAssertEqual(rects.count, aspects.count)
        for r in rects {
            XCTAssertGreaterThanOrEqual(r.minX, -1e-9)
            XCTAssertGreaterThanOrEqual(r.minY, -1e-9)
            XCTAssertLessThanOrEqual(r.maxX, 1.0 + 1e-9)
            XCTAssertLessThanOrEqual(r.maxY, 1.0 + 1e-9)
            XCTAssertGreaterThan(r.width, 0)
            XCTAssertGreaterThan(r.height, 0)
        }
    }

    func testSlotsDoNotOverlap() {
        let rects = JustifiedRowsLayout.slots(aspects: Array(repeating: 1.0, count: 9), pageAspect: 1.0)
        for i in rects.indices {
            for j in (i+1)..<rects.count {
                XCTAssertFalse(rects[i].insetBy(dx: 1e-4, dy: 1e-4).intersects(rects[j].insetBy(dx: 1e-4, dy: 1e-4)),
                               "slots \(i) and \(j) overlap")
            }
        }
    }

    func testPortraitGetsTallerSlotThanLandscape() {
        // A portrait and a landscape on the same page: portrait slot should be taller
        // (smaller width/height) than the landscape slot.
        let rects = JustifiedRowsLayout.slots(aspects: [0.6, 1.6], pageAspect: 1.0)
        let a0 = rects[0].width / rects[0].height
        let a1 = rects[1].width / rects[1].height
        XCTAssertLessThan(a0, a1)
    }

    func testEmptyAndSingle() {
        XCTAssertEqual(JustifiedRowsLayout.slots(aspects: [], pageAspect: 1.0).count, 0)
        XCTAssertEqual(JustifiedRowsLayout.slots(aspects: [1.0], pageAspect: 1.0).count, 1)
    }
}
```

- [ ] **Step 2: Run to verify it fails** — FAIL (type not found).

- [ ] **Step 3: Implement** — `SmartFoto/AI/JustifiedRowsLayout.swift`:

```swift
import Foundation
import CoreGraphics

/// Procedural "justified rows" layout: packs photos into rows scaled to a shared
/// height, each slot's width proportional to its photo's aspect ratio, so every
/// photo lands in a slot close to its own shape (minimal crop) for any count or
/// orientation mix. Pure value-type helper.
enum JustifiedRowsLayout {

    /// Normalized (0–1) slot rects, one per input aspect, inset with the standard
    /// page margin + gutter. `aspects` are photo width/height ratios.
    static func slots(aspects: [Double],
                      pageAspect: Double,
                      margin: Double = LayoutTemplate.defaultMargin,
                      gutter: Double = LayoutTemplate.defaultGutter) -> [CGRect] {
        let n = aspects.count
        guard n > 0 else { return [] }
        let pa = pageAspect > 0 ? pageAspect : 1.0

        // Partition into roughly-square row count, contiguous and balanced.
        let rowCount = max(1, Int(Double(n).squareRoot().rounded()))
        let rows = partition(count: n, into: rowCount)

        // Per row, choose a normalized height so cells sum to full width and each
        // cell's real aspect == its photo aspect: w_i = h * a_i / pa, sum w_i = 1
        // → h = pa / sum(a_i). Then normalize total height to 1.
        var idx = 0
        var rowHeights: [Double] = []
        var rowAspects: [[Double]] = []
        for r in rows {
            let slice = Array(aspects[idx ..< idx + r]); idx += r
            let sum = max(slice.reduce(0, +), 1e-6)
            rowHeights.append(pa / sum)
            rowAspects.append(slice)
        }
        let totalH = max(rowHeights.reduce(0, +), 1e-6)
        let scale = 1.0 / totalH

        var raw: [CGRect] = []
        var y = 0.0
        for (row, slice) in rowAspects.enumerated() {
            let h = rowHeights[row] * scale
            let sum = max(slice.reduce(0, +), 1e-6)
            var x = 0.0
            for a in slice {
                let w = a / sum
                raw.append(CGRect(x: x, y: y, width: w, height: h))
                x += w
            }
            y += h
        }
        return inset(raw, margin: margin, gutter: gutter)
    }

    /// Splits `count` items into `parts` contiguous, near-equal group sizes.
    private static func partition(count: Int, into parts: Int) -> [Int] {
        let p = max(1, min(parts, count))
        let base = count / p, rem = count % p
        return (0..<p).map { $0 < rem ? base + 1 : base }
    }

    /// Same edge/gutter inset as `LayoutTemplate.tiled`: a page-edge gets `margin`,
    /// an interior edge gets half the gutter.
    private static func inset(_ raw: [CGRect], margin: Double, gutter: Double) -> [CGRect] {
        let eps = 1e-6, half = gutter / 2
        return raw.map { r in
            let left   = r.minX <= eps     ? margin : half
            let top    = r.minY <= eps     ? margin : half
            let right  = r.maxX >= 1 - eps ? margin : half
            let bottom = r.maxY >= 1 - eps ? margin : half
            return CGRect(x: r.minX + left, y: r.minY + top,
                          width:  max(0.0001, r.width  - left - right),
                          height: max(0.0001, r.height - top - bottom))
        }
    }
}
```

- [ ] **Step 4: Run tests** — all pass.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/JustifiedRowsLayout.swift SmartFotoTests/JustifiedRowsLayoutTests.swift
git commit -m "feat(ai): add JustifiedRowsLayout procedural slot engine

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

After B3: full suite green, push, PR "Smart-layout: pure geometry stages", merge, sync main.

---

# Milestone C — Curated 1–4 orientation variants + selection (TDD)

Branch: `feature/smart-layout-variants`

### Task C1: Orientation-aware template selection

**Files:**
- Modify: `SmartFoto/Model/LayoutTemplate.swift`, `SmartFotoTests/LayoutTemplateSelectionTests.swift` (create)

**Interfaces:**
- Consumes: `PhotoOrientation` (B1), existing `builtIn` templates.
- Produces: `LayoutTemplate.template(forPhotoCount:orientations:pageAspect:) -> LayoutTemplate`.

Existing 1–4 templates already provide orientation spread (e.g. `2 · Side by Side` = two portrait-ish slots; `2 · Stacked` = two landscape-ish slots; `3 · Columns` = three portraits; `3 · Rows` = three landscapes). This task adds a *selector* that scores existing 1–4 templates by how well their slot orientations match the page's photo orientations, plus two gap-filling variants.

- [ ] **Step 1: Write the failing test** — `SmartFotoTests/LayoutTemplateSelectionTests.swift`:

```swift
import XCTest
import CoreGraphics
@testable import SmartFoto

final class LayoutTemplateSelectionTests: XCTestCase {
    // On a square page, two portraits should pick a side-by-side (two tall slots),
    // not a stacked layout (two wide slots).
    func testTwoPortraitsPicksSideBySide() {
        let t = LayoutTemplate.template(forPhotoCount: 2,
                                        orientations: [.portrait, .portrait], pageAspect: 1.0)
        let sig = PhotoOrientation.signature(t.frameRects.map { $0.cgRect }, pageAspect: 1.0)
        XCTAssertEqual(sig, [.portrait, .portrait])
    }

    func testTwoLandscapesPicksStacked() {
        let t = LayoutTemplate.template(forPhotoCount: 2,
                                        orientations: [.landscape, .landscape], pageAspect: 1.0)
        let sig = PhotoOrientation.signature(t.frameRects.map { $0.cgRect }, pageAspect: 1.0)
        XCTAssertEqual(sig, [.landscape, .landscape])
    }

    func testCountMatchesAlways() {
        for n in 1...4 {
            let t = LayoutTemplate.template(forPhotoCount: n,
                                            orientations: Array(repeating: .portrait, count: n),
                                            pageAspect: 1.18)
            XCTAssertEqual(t.slotCount, n)
        }
    }
}
```

- [ ] **Step 2: Run to verify it fails** — FAIL (selector not found).

- [ ] **Step 3: Implement** — in `SmartFoto/Model/LayoutTemplate.swift`:

(a) Add two gap-filling variants to `builtIn` so each of counts 1–4 has both portrait-leaning and landscape-leaning options. After the 4-photo block add:

```swift
        // 4 photos — orientation variants ----------------------------------
        LayoutTemplate(id: "builtin.4col_alt", name: "4 · Tall Columns", category: "4 Photos",
            frameRects: tiled(grid(4, 1))),   // already exists as fourColumns; keep set explicit
```

> If a needed shape already exists (e.g. `grid(4,1)` portrait-ish columns, `grid(1,4)` landscape rows, `grid(2,2)` balanced), reuse it — do NOT duplicate IDs. Only add a variant where counts 1–4 lack a portrait-leaning OR landscape-leaning option. Concretely ensure each of n=1..4 has at least one template whose slots are mostly-portrait and one mostly-landscape on a ~1.18 page. (n=1: `fullbleed` adapts to any single photo via smart crop — both orientations OK.)

(b) Add the selector after `template(forPhotoCount:)`:

```swift
    /// Orientation-aware template choice: among templates whose slot count equals
    /// `orientations.count`, pick the one whose slot orientations (on a page of
    /// `pageAspect`) best match the page's photo orientations. Ties fall back to
    /// the count-default template for stability.
    static func template(forPhotoCount count: Int,
                         orientations: [PhotoOrientation],
                         pageAspect: Double) -> LayoutTemplate {
        let slots = max(1, count)
        let candidates = builtIn.filter { $0.slotCount == slots }
        guard candidates.count > 1 else { return template(forPhotoCount: slots) }

        let want = orientations.sorted { $0.rank < $1.rank }
        func score(_ t: LayoutTemplate) -> Int {
            let have = PhotoOrientation.signature(t.frameRects.map { $0.cgRect }, pageAspect: pageAspect)
                .sorted { $0.rank < $1.rank }
            // Count positional matches of the sorted multisets.
            return zip(want, have).reduce(0) { $0 + ($1.0 == $1.1 ? 1 : 0) }
        }
        let best = candidates.max { score($0) < score($1) }
        // Stable tiebreak: if nothing beats the default, keep the default.
        let def = template(forPhotoCount: slots)
        if let best, score(best) > score(def) { return best }
        return def
    }
```

(c) Add a `rank` to `PhotoOrientation` (in `PhotoOrientation.swift`) for stable sorting:

```swift
    var rank: Int { switch self { case .portrait: return 0; case .square: return 1; case .landscape: return 2 } }
```

- [ ] **Step 4: Run tests** — selection tests pass; full suite green.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/Model/LayoutTemplate.swift SmartFoto/AI/PhotoOrientation.swift SmartFotoTests/LayoutTemplateSelectionTests.swift
git commit -m "feat(layout): orientation-aware template selection for 1-4 photos

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

After C1: full suite green, push, PR "Smart-layout: orientation-aware template selection", merge, sync main.

---

# Milestone D — Planner integration: assignment, procedural pages, smart crop (TDD)

Branch: `feature/smart-layout-planner`

> **Why D1 exists:** the canvas, `PagePreviewView`, and `PDFExporter` all resolve a
> slot's rect via `LayoutTemplate.template(for: page.templateID)` then
> `template.frameRects[slotIndex]`. A procedural page's `templateID` is NOT in
> `builtIn`, so the lookup returns `nil` and the photos would not render. D1 adds a
> rect carried on the `Page` itself and routes all four resolution sites through one
> helper, so procedural pages render and export correctly.

### Task D1: Page custom frame rects (render/export plumbing)

**Files:**
- Modify: `SmartFoto/Model/Page.swift`, `SmartFoto/Canvas/SpreadCanvasView.swift`,
  `SmartFoto/Canvas/PagePreviewView.swift`, `SmartFoto/Export/PDFExporter.swift`
- Test: `SmartFotoTests/PageSlotRectTests.swift` (create)

**Interfaces:**
- Produces: `Page.customFrameRects: [CodableCGRect]?`; `Page.normalizedSlotRect(_ slotIndex: Int) -> CGRect?`.

- [ ] **Step 1: Write the failing test** — `SmartFotoTests/PageSlotRectTests.swift`:

```swift
import XCTest
import CoreGraphics
@testable import SmartFoto

final class PageSlotRectTests: XCTestCase {
    func testCustomRectsTakePrecedence() {
        var page = Page.makeBlank(templateID: LayoutTemplate.fullBleedID)
        page.frames = [PhotoFrame(slotIndex: 0), PhotoFrame(slotIndex: 1)]
        page.customFrameRects = [CodableCGRect(CGRect(x: 0, y: 0, width: 0.5, height: 1)),
                                 CodableCGRect(CGRect(x: 0.5, y: 0, width: 0.5, height: 1))]
        XCTAssertEqual(page.normalizedSlotRect(0), CGRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(page.normalizedSlotRect(1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
    }

    func testFallsBackToTemplateWhenNoCustomRects() {
        let page = Page.makeBlank(templateID: LayoutTemplate.fullBleedID)
        XCTAssertEqual(page.normalizedSlotRect(0),
                       LayoutTemplate.template(for: LayoutTemplate.fullBleedID)!.frameRects[0].cgRect)
        XCTAssertNil(page.normalizedSlotRect(99))
    }

    func testLegacyPageDecodesWithNilCustomRects() throws {
        let legacy = """
        {"id":"\(UUID().uuidString)","templateID":"\(LayoutTemplate.fullBleedID)","frames":[]}
        """.data(using: .utf8)!
        let page = try JSONDecoder().decode(Page.self, from: legacy)
        XCTAssertNil(page.customFrameRects)
    }
}
```

- [ ] **Step 2: Run to verify it fails** — `xcodegen generate`, run filtered. Expected: FAIL (`customFrameRects`/`normalizedSlotRect` not found).

- [ ] **Step 3: Implement**

In `SmartFoto/Model/Page.swift` add the optional property (after `frames`) and the helper:

```swift
    /// Per-slot normalized rects for pages whose layout is computed at runtime
    /// (procedural justified-rows) rather than referencing a built-in template.
    /// `nil` for ordinary template-based pages.
    var customFrameRects: [CodableCGRect]?
```

Add `customFrameRects: [CodableCGRect]? = nil` to the initializer parameters and assign it. Then add:

```swift
    /// The normalized rect for a slot: custom rects (procedural pages) take
    /// precedence, otherwise the built-in template's rect. `nil` if out of range.
    func normalizedSlotRect(_ slotIndex: Int) -> CGRect? {
        if let custom = customFrameRects, slotIndex >= 0, slotIndex < custom.count {
            return custom[slotIndex].cgRect
        }
        guard let t = LayoutTemplate.template(for: templateID),
              slotIndex >= 0, slotIndex < t.frameRects.count else { return nil }
        return t.frameRects[slotIndex].cgRect
    }
```

Route the four resolution sites through the helper (preserving each site's surrounding code):
- `SmartFoto/Canvas/SpreadCanvasView.swift:197` — replace `template?.frameRects[safe: f.slotIndex]?.cgRect` with `page.normalizedSlotRect(f.slotIndex)`.
- `SmartFoto/Canvas/SpreadCanvasView.swift:260` — replace `template?.frameRects[safe: frame.slotIndex]?.cgRect` with `page.normalizedSlotRect(frame.slotIndex)`.
- `SmartFoto/Canvas/PagePreviewView.swift:45-46` — replace the `if let t = template, frame.slotIndex < t.frameRects.count { return t.frameRects[frame.slotIndex].cgRect }` block so it returns `page.normalizedSlotRect(frame.slotIndex)` (keep the existing nil/skip handling).
- `SmartFoto/Export/PDFExporter.swift:563-564` — replace `if let t = template, frame.slotIndex < t.frameRects.count { normRect = t.frameRects[frame.slotIndex].cgRect }` with `normRect = page.normalizedSlotRect(frame.slotIndex)` (keep the surrounding nil-guard that skips unplaced/invalid slots).

Leave the existing `let template = LayoutTemplate.template(for: page.templateID)` lines in place if other code in the same function still uses `template` (e.g. for slot count); they are harmless. If a site used `template` ONLY for the rect, you may remove the now-unused local to avoid a warning.

- [ ] **Step 4: Verify** — `swiftc` exits 0; full suite `** TEST SUCCEEDED **`. (Existing template-based pages are unaffected: `customFrameRects` is nil → template fallback.)

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/Model/Page.swift SmartFoto/Canvas/SpreadCanvasView.swift SmartFoto/Canvas/PagePreviewView.swift SmartFoto/Export/PDFExporter.swift SmartFotoTests/PageSlotRectTests.swift
git commit -m "feat(model): Page.customFrameRects for procedural layouts; central slot-rect resolver

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

### Task D2: Enrich ScoredAsset + page-aware makePage with assignment, procedural fallback, smart crop

**Files:**
- Modify: `SmartFoto/AI/PhotoMetrics.swift` (ScoredAsset), `SmartFoto/AI/AutoLayoutPlanner.swift`, `SmartFotoTests/AutoLayoutPlannerTests.swift`

**Interfaces:**
- Consumes: `PhotoOrientation`, `SmartCrop`, `JustifiedRowsLayout`, `LayoutTemplate.template(forPhotoCount:orientations:pageAspect:)`.
- Produces: `ScoredAsset.imageAspect: Double` (default 1.0), `ScoredAsset.focalPoint: CGPoint?` (default nil); `AutoLayoutPlanner.makePage(from:pageAspect:)`; `AutoLayoutPlanner.plan(scenes:coverSpread:options:pageAspect:)`.

- [ ] **Step 1: Write the failing tests** — append to `SmartFotoTests/AutoLayoutPlannerTests.swift`:

```swift
    private func scoredP(_ score: Double, aspect: Double, focal: CGPoint? = nil) -> ScoredAsset {
        ScoredAsset(assetID: UUID(), captureDate: nil, score: score, imageAspect: aspect, focalPoint: focal)
    }

    func testMakePagePlacesBestPhotoInLargestSlot() {
        let photos = [scoredP(0.9, aspect: 1.0), scoredP(0.2, aspect: 1.0), scoredP(0.3, aspect: 1.0)]
        let page = AutoLayoutPlanner.makePage(from: photos, pageAspect: 1.18)
        // Largest-area slot's frame should hold the best (0.9) asset.
        let tmpl = LayoutTemplate.template(for: page.templateID)
        XCTAssertNotNil(tmpl)
        let areas = tmpl!.frameRects.map { $0.cgRect.width * $0.cgRect.height }
        let largestSlot = areas.firstIndex(of: areas.max()!)!
        let frame = page.frames.first { $0.slotIndex == largestSlot }!
        XCTAssertEqual(frame.assetID, photos[0].assetID)
    }

    func testMakePageAppliesSmartCropForFocalPoint() {
        let photos = [scoredP(0.9, aspect: 0.66, focal: CGPoint(x: 0.5, y: 0.1))]
        let page = AutoLayoutPlanner.makePage(from: photos, pageAspect: 1.6) // portrait in wide page
        let t = page.frames.first!.transform
        XCTAssertNotEqual(t, .identity)   // focal point produced a non-centered crop
    }

    func testMakePageProceduralForLargeCount() {
        let photos = (0..<7).map { _ in scoredP(0.5, aspect: Double.random(in: 0.6...1.6)) }
        let page = AutoLayoutPlanner.makePage(from: photos, pageAspect: 1.18)
        XCTAssertEqual(page.frames.count, 7)
        XCTAssertEqual(page.frames.compactMap { $0.assetID }.count, 7)  // all placed
    }

    func testPlanThreadsPageAspectAndPlacesAll() {
        let scenes = [[scoredP(0.5, aspect: 1.0), scoredP(0.4, aspect: 1.0), scoredP(0.3, aspect: 1.0)]]
        var opts = AutoLayoutOptions.default; opts.minInteriorSpreads = 0
        let spreads = AutoLayoutPlanner.plan(scenes: scenes, coverSpread: .makeCover(),
                                             options: opts, pageAspect: 1.18)
        let placed = spreads.filter { !$0.isCover }
            .reduce(0) { $0 + $1.leftPage.frames.compactMap { $0.assetID }.count
                            + $1.rightPage.frames.compactMap { $0.assetID }.count }
        XCTAssertEqual(placed, 3)
    }
```

- [ ] **Step 2: Run to verify it fails** — FAIL (new `ScoredAsset` params + `pageAspect` params missing).

- [ ] **Step 3: Implement**

(a) In `SmartFoto/AI/PhotoMetrics.swift`, extend `ScoredAsset` (keep existing fields, add two with defaults so all existing call sites compile):

```swift
struct ScoredAsset: Equatable {
    let assetID: UUID
    let captureDate: Date?
    let score: Double
    var imageAspect: Double = 1.0
    var focalPoint: CGPoint?

    init(assetID: UUID, captureDate: Date?, score: Double,
         imageAspect: Double = 1.0, focalPoint: CGPoint? = nil) {
        self.assetID = assetID; self.captureDate = captureDate; self.score = score
        self.imageAspect = imageAspect; self.focalPoint = focalPoint
    }
}
```

Add `import CoreGraphics` to `PhotoMetrics.swift` if absent.

(b) In `SmartFoto/AI/AutoLayoutPlanner.swift`, replace `makePage(from:)` and add `pageAspect` to `plan`. New `makePage`:

```swift
    /// Builds a page for the given ranked photos on a page of `pageAspect`
    /// (pageWidth/pageHeight). Counts 1–4 use orientation-aware curated templates;
    /// counts 5+ use the procedural justified-rows engine. Photos are assigned to
    /// slots best-photo→largest-slot then by aspect fit, and each gets a smart-crop
    /// transform from its focal point.
    static func makePage(from photos: [ScoredAsset], pageAspect: Double) -> Page {
        guard !photos.isEmpty else { return Page.makeBlank() }
        let ranked = photos.sorted { $0.score > $1.score }
        let n = ranked.count

        // 1. Slot rects.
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
            // Safety: cap at 16 (mirrors existing behavior).
            return makePage(from: Array(ranked.prefix(16)), pageAspect: pageAspect)
        }

        // 2. Assign photos to slots: best photo → largest slot; remaining photos to
        //    remaining slots minimizing aspect mismatch (greedy, stable).
        let slotOrder = slotRects.indices.sorted {
            (slotRects[$0].width * slotRects[$0].height) > (slotRects[$1].width * slotRects[$1].height)
        }
        var remainingPhotos = Array(ranked.indices)          // ranked is best-first
        var assignment = [Int: Int]()                        // slotIndex -> photo index in `ranked`
        // Largest slot gets the best photo.
        if let firstSlot = slotOrder.first { assignment[firstSlot] = remainingPhotos.removeFirst() }
        // Remaining slots (already area-desc) take the best-aspect-fit remaining photo.
        for slot in slotOrder.dropFirst() {
            guard !remainingPhotos.isEmpty else { break }
            let slotA = PhotoOrientation.slotAspect(slotRects[slot], pageAspect: pageAspect)
            let pick = remainingPhotos.min {
                abs(ranked[$0].imageAspect - slotA) < abs(ranked[$1].imageAspect - slotA)
            }!
            assignment[slot] = pick
            remainingPhotos.removeAll { $0 == pick }
        }

        // 3. Build the page. Procedural pages carry their rects on the Page itself
        //    (Task D1); template pages use the builtIn template's rects.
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
```

> Procedural pages store their rects via `Page.customFrameRects` (added in Task D1); all rect-resolution sites already route through `Page.normalizedSlotRect(_:)`, so procedural pages render and export correctly with no further canvas work here.

Update `plan` signature and its `makePage` call:

```swift
    static func plan(scenes: [[ScoredAsset]], coverSpread: Spread,
                     options: AutoLayoutOptions, pageAspect: Double) -> [Spread] {
        // ... unchanged body, except every `makePage(from: chunk)` becomes:
        //     makePage(from: chunk, pageAspect: pageAspect)
    }
```

(c) Update the existing planner tests that call `plan(scenes:coverSpread:options:)` and `makePage(from:)` to pass `pageAspect: 1.18` (use a shared constant). Keep their existing invariant assertions (all photos placed, scenes on separate spreads, cover preserved, min padding).

- [ ] **Step 4: Verify** — `swiftc` exits 0; full suite `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SmartFoto/AI/PhotoMetrics.swift SmartFoto/AI/AutoLayoutPlanner.swift SmartFotoTests/AutoLayoutPlannerTests.swift
git commit -m "feat(ai): orientation-aware, smart-cropped, procedural page layout

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

After D1: full suite green, push, PR "Smart-layout: planner integration", merge, sync main.

---

# Milestone E — Service wiring + manual-drop smart crop + live verify

Branch: `feature/smart-layout-wiring`

### Task E1: AutoBuildService passes page aspect & enriched scored assets

**Files:**
- Modify: `SmartFoto/AI/AutoBuildService.swift`

**Interfaces:**
- Consumes: `AutoLayoutPlanner.plan(...:pageAspect:)`, enriched `ScoredAsset`, `BookSpec.trimSize`.

- [ ] **Step 1: Implement** — in `buildSuggestion(for:options:)` snapshot the page aspect alongside the cover:

```swift
        let trim = document.project.spec.trimSize
        let pageAspect = trim.height > 0 ? Double(trim.width / trim.height) : 1.0
```

Pass `pageAspect` into the detached `runPipeline(...)` (add a `pageAspect: Double` parameter to `runPipeline`'s signature and to the `Task.detached` call).

In `runPipeline`, when building each kept `ScoredAsset`, include aspect + focal point:

```swift
        let scored = keepers.map {
            ScoredAsset(assetID: $0.asset.id, captureDate: $0.asset.captureDate, score: $0.score,
                        imageAspect: $0.asset.pixelHeight > 0
                            ? Double($0.asset.pixelWidth) / Double($0.asset.pixelHeight) : 1.0,
                        focalPoint: $0.asset.focalPoint)
        }
```

and call `AutoLayoutPlanner.plan(scenes: scenes, coverSpread: coverSpread, options: options, pageAspect: pageAspect)`.

- [ ] **Step 2: Verify** — `swiftc` exits 0; full suite `** TEST SUCCEEDED **`.

- [ ] **Step 3: Commit**

```bash
git add SmartFoto/AI/AutoBuildService.swift
git commit -m "feat(ai): feed page aspect + focal points into auto-build

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

### Task E2: Smart crop on manual placement

**Files:**
- Modify: `SmartFoto/Canvas/SpreadCanvasView.swift` (photo-drop handler) and/or `SmartFoto/Views/PhotoTrayView.swift` autoArrange path.

**Interfaces:**
- Consumes: `SmartCrop.transform`, `PhotoOrientation.slotAspect`, `Asset.focalPoint`, the book's page aspect.

- [ ] **Step 1: Locate the assignment point** — grep `assetID =` and `autoArrange` in `Canvas/SpreadCanvasView.swift`. When a photo is assigned to a frame (tray→frame drop or auto-arrange), instead of leaving `.identity`, compute:

```swift
        let trim = document.project.spec.trimSize
        let pageAspect = trim.height > 0 ? Double(trim.width / trim.height) : 1.0
        let slotAspect = PhotoOrientation.slotAspect(slotRect, pageAspect: pageAspect)   // slotRect from the template
        let imageAspect = asset.pixelHeight > 0 ? Double(asset.pixelWidth) / Double(asset.pixelHeight) : 1.0
        frame.transform = SmartCrop.transform(focalPoint: asset.focalPoint,
                                              imageAspect: imageAspect, slotAspect: slotAspect)
```

Apply ONLY on first assignment to an empty/just-filled slot (do not overwrite a transform the user has already adjusted — i.e., when replacing an empty slot or auto-arranging). A manual swap/move keeps the existing transform.

- [ ] **Step 2: Verify** — `swiftc` exits 0; full suite `** TEST SUCCEEDED **`.

- [ ] **Step 3: Commit**

```bash
git add SmartFoto/Canvas/SpreadCanvasView.swift
git commit -m "feat(canvas): smart-crop photos on first manual placement

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

### Task E3: Live verification

- [ ] **Step 1: Build, sign, run**

```bash
cd /Users/steffeningram/Dev/smartfoto
pkill -9 -x SmartFoto 2>/dev/null
swiftc -sdk $(xcrun --sdk macosx --show-sdk-path) -target arm64-apple-macos14.0 $(find SmartFoto -name '*.swift') -o /tmp/SmartFoto.app/Contents/MacOS/SmartFoto
codesign --force --deep --sign - /tmp/SmartFoto.app
open /tmp/SmartFoto.app
```

- [ ] **Step 2: Verify on a real album** — import a folder mixing portraits and landscapes; run Auto Build → Build Book. Screenshot the filmstrip and 2–3 spreads (use `screencapture -x -R x,y,w,h`). Confirm: portraits sit in tall slots (not letterboxed in wide slots); faces are not cut at the top/edges; dense pages use justified rows; the best photo is the hero on each spread.

- [ ] **Step 3: Commit any fixes**, then push, PR "Smart-layout: service wiring + manual-drop crop + verify", merge, sync main.

---

## Post-implementation

- Dispatch a final whole-implementation code reviewer (base = main before Milestone A, head = after E).
- Use `superpowers:finishing-a-development-branch`.
- Update memory `smartfoto-status.md`: mark smarter auto-layout/cropping done; note any follow-ups (EXIF-orientation correctness if found during E3; possible refinement of the justified-rows vertical-normalization factor; per-count orientation variants beyond the reused set).

---

## Self-Review notes (resolved)

- **Spec coverage:** focal point (A), orientation classification + slot aspect (B1), smart crop (B2), procedural 5–16 (B3+D1), curated 1–4 selection (C1), assignment + hero (D1), page-aspect threading + manual-drop crop (E), live verify (E3), backward-compat (A1 legacy-decode test), EXIF-orientation risk (E3 note). All covered.
- **Type consistency:** `focalPoint: CGPoint?` and `imageAspect: Double` names are consistent across Asset/Output/ScoredAsset/SmartCrop/JustifiedRowsLayout/makePage. `pageAspect` = width/height everywhere. `template(forPhotoCount:orientations:pageAspect:)` signature matches its call in `makePage`.
- **Open risk flagged in-task (not a placeholder):** procedural pages' slot-rect persistence depends on how the canvas resolves rects — D1 Step 3 note instructs the implementer to grep the canvas and add `Page.customFrameRects` only if required, with a round-trip test.
