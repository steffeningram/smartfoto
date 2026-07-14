# Import Robustness & Review Bug Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close roadmap item P0-4 (import robustness: EXIF-orientation dimensions, skipped-file reporting, duplicate detection) and fix the two remaining review bugs (book-setup undo bypass, undo-comparison performance).

**Architecture:** All import fixes land in `AssetImporter` (pure, testable, no UI) with a new `skipped` channel on `ImportResult`; `PhotoTrayView` surfaces problems in one alert. The undo-bypass fix moves coercion logic into a testable `BookSpec` extension called inside the existing `editor.perform` block. The perf fix strips `assets` before the JSON compare in `DocumentEditor`.

**Tech Stack:** Swift/SwiftUI (macOS 14 target), ImageIO, CryptoKit, XCTest.

## Global Constraints

- Work on branch `feature/production-hardening` (already checked out, clean).
- ⚠️ Bare `xcodebuild` fails on this machine. Always run tests as:
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project SmartFoto.xcodeproj -scheme SmartFoto test`
- After creating ANY new `.swift` file (impl or test), run `xcodegen generate` BEFORE `xcodebuild test`, or you get `Cannot find <Type> in scope`.
- `xcodebuild test` intermittently fails with `Code=4097` / `synchronousRemoteObjectProxy` — that's a flaky test-host connection, NOT a real failure. Re-run (passes within 1–3 tries). Don't change code for it.
- A brand-new test for a not-yet-written symbol is EXPECTED to fail compile with `Cannot find '<Type>' in scope` — that's the TDD red step, not a bug.
- To narrow a test run: append `-only-testing:SmartFotoTests/<ClassName>` to the xcodebuild command.
- Old documents must keep decoding: any new `Asset`/model field must be optional (or defaulted) so synthesized Codable uses `decodeIfPresent`.

---

### Task 1: EXIF-orientation-corrected dimensions at import

`Asset.pixelWidth/pixelHeight` must be **display** dimensions. Today `AssetImporter` copies `kCGImagePropertyPixelWidth/Height` verbatim (storage dims). For EXIF orientations 5–8 (90°-rotated storage, typical phone photos) width/height must be swapped. Export/canvas already decode oriented images, so this fix makes `effectiveDPI`, preflight, and Auto Build orientation classification agree with what's rendered.

**Files:**
- Create: `SmartFotoTests/AssetImporterTests.swift`
- Modify: `SmartFoto/Store/AssetImporter.swift` (metadata block, currently lines 63–85)

**Interfaces:**
- Produces: test helper `writeJPEG(width:height:orientation:)` reused by Tasks 2–3 in the same test file.
- `AssetImporter.importAssets(from:analyze:progress:)` signature unchanged in this task.

- [ ] **Step 1: Write failing tests** — create `SmartFotoTests/AssetImporterTests.swift`:

```swift
import XCTest
import ImageIO
import CoreGraphics
@testable import SmartFoto

final class AssetImporterTests: XCTestCase {

    /// Writes a solid-gray JPEG of the given STORAGE dimensions to a temp file,
    /// optionally tagging an EXIF orientation (1 = upright … 6 = rotate-90-CW).
    func writeJPEG(width: Int, height: Int, orientation: UInt32? = nil,
                   name: String = UUID().uuidString + ".jpg") -> URL {
        let ctx = CGContext(data: nil, width: width, height: height,
                            bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = ctx.makeImage()!
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        var props: [CFString: Any] = [:]
        if let orientation { props[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        CGImageDestinationFinalize(dest)
        return url
    }

    func test_import_keepsDimensionsForUprightOrientation() {
        let url = writeJPEG(width: 400, height: 300, orientation: 1)
        let result = AssetImporter.importAssets(from: [url])
        XCTAssertEqual(result.assets.count, 1)
        XCTAssertEqual(result.assets[0].pixelWidth, 400)
        XCTAssertEqual(result.assets[0].pixelHeight, 300)
    }

    func test_import_keepsDimensionsWhenNoOrientationTag() {
        let url = writeJPEG(width: 400, height: 300, orientation: nil)
        let result = AssetImporter.importAssets(from: [url])
        XCTAssertEqual(result.assets.count, 1)
        XCTAssertEqual(result.assets[0].pixelWidth, 400)
        XCTAssertEqual(result.assets[0].pixelHeight, 300)
    }

    func test_import_swapsDimensionsForRotatedEXIFOrientation() {
        // Orientation 6: stored landscape, displays as portrait.
        let url = writeJPEG(width: 400, height: 300, orientation: 6)
        let result = AssetImporter.importAssets(from: [url])
        XCTAssertEqual(result.assets.count, 1)
        XCTAssertEqual(result.assets[0].pixelWidth, 300)
        XCTAssertEqual(result.assets[0].pixelHeight, 400)
    }
}
```

- [ ] **Step 2: Regenerate project and verify the rotation test fails**
  Run: `xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project SmartFoto.xcodeproj -scheme SmartFoto test -only-testing:SmartFotoTests/AssetImporterTests`
  Expected: `test_import_swapsDimensionsForRotatedEXIFOrientation` FAILS (asserts 300, gets 400); the other two PASS.

- [ ] **Step 3: Implement the swap** — in `SmartFoto/Store/AssetImporter.swift`, replace the two dimension lines inside the `if let props` block:

```swift
                // Storage dims from ImageIO; EXIF orientations 5–8 store the
                // image rotated 90°, so report DISPLAY dims (swap w/h) to match
                // the oriented decode used by canvas thumbnails and export.
                let rawW = (props[kCGImagePropertyPixelWidth]  as? Int) ?? 0
                let rawH = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
                let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
                let swapped = (5...8).contains(orientation)
                pixelWidth  = swapped ? rawH : rawW
                pixelHeight = swapped ? rawW : rawH
```

- [ ] **Step 4: Run the test class again** — same command as Step 2. Expected: all 3 PASS.
- [ ] **Step 5: Run the FULL suite** (orientation feeds Auto Build/preflight tests): drop `-only-testing:…`. Expected: all tests pass (175 pre-existing + 3 new).
- [ ] **Step 6: Commit**

```bash
git add SmartFotoTests/AssetImporterTests.swift SmartFoto/Store/AssetImporter.swift
git commit -m "fix(import): report display dimensions for EXIF-rotated photos"
```

---

### Task 2: Skipped-file reporting (no more silent drops)

**Files:**
- Modify: `SmartFoto/Store/AssetImporter.swift` (`ImportResult` struct ~line 8; loop guards ~lines 56, 64; add a zero-dimension guard after the metadata block)
- Test: `SmartFotoTests/AssetImporterTests.swift` (append)

**Interfaces:**
- Produces: `struct SkippedImport: Equatable { let fileName: String; let reason: String }` (top level, in AssetImporter.swift) and `ImportResult.skipped: [SkippedImport]` — consumed by Task 4's UI and Task 3's dedup.

- [ ] **Step 1: Write failing tests** — append to `AssetImporterTests`:

```swift
    func test_import_reportsUnreadableFileAsSkipped() {
        let missing = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("does-not-exist-\(UUID().uuidString).jpg")
        let result = AssetImporter.importAssets(from: [missing])
        XCTAssertTrue(result.assets.isEmpty)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertEqual(result.skipped[0].fileName, missing.lastPathComponent)
        XCTAssertEqual(result.skipped[0].reason, "Couldn't read the file")
    }

    func test_import_reportsNonImageFileAsSkipped() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("not-an-image-\(UUID().uuidString).jpg")
        try! Data("plain text".utf8).write(to: url)
        let result = AssetImporter.importAssets(from: [url])
        XCTAssertTrue(result.assets.isEmpty)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertEqual(result.skipped[0].reason, "Not a readable image")
    }

    func test_import_goodAndBadMix_importsGoodAndReportsBad() {
        let good = writeJPEG(width: 100, height: 100)
        let bad = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("missing-\(UUID().uuidString).jpg")
        let result = AssetImporter.importAssets(from: [good, bad])
        XCTAssertEqual(result.assets.count, 1)
        XCTAssertEqual(result.skipped.count, 1)
    }
```

- [ ] **Step 2: Verify compile failure** — run the AssetImporterTests-only command from Task 1 Step 2 (no `xcodegen` needed; no new file). Expected: build FAILS with `value of type 'ImportResult' has no member 'skipped'`.
- [ ] **Step 3: Implement.** In `AssetImporter.swift`:

  3a. Above `ImportResult`, add:

```swift
/// A file that could not be imported, and why — surfaced to the user after import.
struct SkippedImport: Equatable {
    let fileName: String
    let reason: String
}
```

  3b. Add to `ImportResult` (defaulted so the existing memberwise call still compiles):

```swift
    /// Files that were not imported, with a user-facing reason.
    var skipped: [SkippedImport] = []
```

  3c. In `importAssets`, add `var skipped: [SkippedImport] = []` next to the other accumulators, then replace the two silent guards and add a dimension guard:

```swift
            guard let data = try? Data(contentsOf: url) else {
                skipped.append(SkippedImport(fileName: url.lastPathComponent,
                                             reason: "Couldn't read the file"))
                continue
            }
```

```swift
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                skipped.append(SkippedImport(fileName: url.lastPathComponent,
                                             reason: "Not a readable image"))
                continue
            }
```

  After the `if let props … else { pixelWidth = 0; pixelHeight = 0 }` block (before thumbnail generation):

```swift
            guard pixelWidth > 0, pixelHeight > 0 else {
                skipped.append(SkippedImport(fileName: url.lastPathComponent,
                                             reason: "Image has no pixel dimensions"))
                continue
            }
```

  3d. Return it: `return ImportResult(assets: assets, assetData: assetData, thumbnailData: thumbnailData, skipped: skipped)`

- [ ] **Step 4: Run AssetImporterTests-only.** Expected: all PASS.
- [ ] **Step 5: Commit**

```bash
git add SmartFoto/Store/AssetImporter.swift SmartFotoTests/AssetImporterTests.swift
git commit -m "feat(import): report skipped files with reasons instead of silent drops"
```

---

### Task 3: Duplicate detection on re-import

**Files:**
- Modify: `SmartFoto/Model/Asset.swift` (new optional `contentHash` field + init param)
- Modify: `SmartFoto/Store/AssetImporter.swift` (hash + dedup in the loop; new `existingHashes` param)
- Test: `SmartFotoTests/AssetImporterTests.swift` (append), `SmartFotoTests/AssetCodableTests.swift` (append)

**Interfaces:**
- Produces: `Asset.contentHash: String?` (SHA-256 hex of original file bytes); `importAssets(from:analyze:existingHashes:progress:)` where `existingHashes: Set<String> = []`. Task 4 passes `Set(document.project.assets.compactMap(\.contentHash))`.

- [ ] **Step 1: Write failing tests** — append to `AssetImporterTests`:

```swift
    func test_import_setsContentHash() {
        let url = writeJPEG(width: 100, height: 100)
        let result = AssetImporter.importAssets(from: [url])
        XCTAssertEqual(result.assets[0].contentHash?.count, 64) // SHA-256 hex
    }

    func test_import_skipsDuplicateWithinSameBatch() {
        let url = writeJPEG(width: 100, height: 100)
        let result = AssetImporter.importAssets(from: [url, url])
        XCTAssertEqual(result.assets.count, 1)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertEqual(result.skipped[0].reason, "Already imported")
    }

    func test_import_skipsDuplicateOfExistingAsset() {
        let url = writeJPEG(width: 100, height: 100)
        let first = AssetImporter.importAssets(from: [url])
        let second = AssetImporter.importAssets(
            from: [url],
            existingHashes: Set(first.assets.compactMap(\.contentHash)))
        XCTAssertTrue(second.assets.isEmpty)
        XCTAssertEqual(second.skipped.first?.reason, "Already imported")
    }
```

  And append to `AssetCodableTests` (backward compat — old documents have no `contentHash` key):

```swift
    func test_assetWithoutContentHash_decodesAsNil() throws {
        let json = """
        {"id":"\(UUID().uuidString)","originalFileName":"a.jpg","relativePath":"a",
         "thumbnailRelativePath":"at","pixelWidth":10,"pixelHeight":10}
        """
        let asset = try JSONDecoder().decode(Asset.self, from: Data(json.utf8))
        XCTAssertNil(asset.contentHash)
    }
```

- [ ] **Step 2: Verify compile failure** — run only `SmartFotoTests/AssetImporterTests`. Expected: build FAILS with `has no member 'contentHash'`.
- [ ] **Step 3: Implement.**

  3a. `Asset.swift` — after `focalPoint`, add property; add init param `contentHash: String? = nil` (last position) and `self.contentHash = contentHash`:

```swift
    /// SHA-256 hex digest of the original file bytes, used to skip re-imports
    /// of the same photo. `nil` for assets imported before dedup existed.
    var contentHash: String?
```

  3b. `AssetImporter.swift` — add `import CryptoKit` at the top. Change the signature:

```swift
    static func importAssets(
        from urls: [URL],
        analyze: Bool = false,
        existingHashes: Set<String> = [],
        progress: ((_ completed: Int, _ total: Int) -> Void)? = nil
    ) -> ImportResult {
```

  In the loop, right after the `Data(contentsOf:)` guard (before `CGImageSourceCreateWithData`), with `var seenHashes = existingHashes` declared next to the accumulators:

```swift
            let contentHash = SHA256.hash(data: data)
                .map { String(format: "%02x", $0) }.joined()
            guard !seenHashes.contains(contentHash) else {
                skipped.append(SkippedImport(fileName: url.lastPathComponent,
                                             reason: "Already imported"))
                continue
            }
```

  Insert `seenHashes.insert(contentHash)` right before `assets.append(asset)` (only counted once actually imported), and pass `contentHash: contentHash` to the `Asset(...)` initializer.

- [ ] **Step 4: Run AssetImporterTests + AssetCodableTests only.** Expected: all PASS.
- [ ] **Step 5: Run the FULL suite.** Expected: all pass.
- [ ] **Step 6: Commit**

```bash
git add SmartFoto/Model/Asset.swift SmartFoto/Store/AssetImporter.swift SmartFotoTests/AssetImporterTests.swift SmartFotoTests/AssetCodableTests.swift
git commit -m "feat(import): skip duplicate photos via content hash"
```

---

### Task 4: Surface import problems in the UI

View-layer task (this project does not unit-test views): wire `ImportResult.skipped` and `fileImporter` failures into one alert on `PhotoTrayView`.

**Files:**
- Modify: `SmartFoto/Views/PhotoTrayView.swift` (state vars ~line 27; `body` after the `.sheet` modifier ~line 87; `handleImport` ~lines 196–219)

**Interfaces:**
- Consumes: `SkippedImport`, `ImportResult.skipped`, `importAssets(from:analyze:existingHashes:progress:)`, `Asset.contentHash` (Tasks 2–3).

- [ ] **Step 1: Add state** next to `importTotal`:

```swift
    /// Problems from the last import (skipped files / picker failure), shown in one alert.
    @State private var importProblems: [SkippedImport] = []
    @State private var showImportProblems = false
```

- [ ] **Step 2: Add the alert** directly after the `.sheet(isPresented: $isImportingPhotos)` modifier:

```swift
        .alert("Some photos weren't imported", isPresented: $showImportProblems) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importProblemSummary)
        }
```

  And add the helper alongside the other private helpers:

```swift
    private var importProblemSummary: String {
        let shown = importProblems.prefix(8).map { "\($0.fileName): \($0.reason)" }
        let extra = importProblems.count - shown.count
        return shown.joined(separator: "\n") + (extra > 0 ? "\n…and \(extra) more" : "")
    }
```

- [ ] **Step 3: Rewrite `handleImport`** to handle failure, pass existing hashes, and surface skips (the `DispatchQueue` off-main structure stays exactly as-is):

```swift
    private func handleImport(result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importProblems = [SkippedImport(fileName: "Photo picker",
                                            reason: error.localizedDescription)]
            showImportProblems = true
        case .success(let urls):
            guard !urls.isEmpty else { return }
            importCompleted = 0
            importTotal = urls.count
            isImportingPhotos = true
            let existingHashes = Set(document.project.assets.compactMap(\.contentHash))

            // Import + on-device analysis are CPU/IO heavy — keep off the main thread.
            DispatchQueue.global(qos: .userInitiated).async {
                let importResult = AssetImporter.importAssets(
                    from: urls,
                    analyze: true,
                    existingHashes: existingHashes
                ) { completed, total in
                    DispatchQueue.main.async {
                        importCompleted = completed
                        importTotal = total
                    }
                }
                DispatchQueue.main.async {
                    document.project.assets.append(contentsOf: importResult.assets)
                    document.pendingAssetData.merge(importResult.assetData) { _, new in new }
                    document.pendingThumbnailData.merge(importResult.thumbnailData) { _, new in new }
                    isImportingPhotos = false
                    if !importResult.skipped.isEmpty {
                        importProblems = importResult.skipped
                        showImportProblems = true
                    }
                }
            }
        }
    }
```

  ⚠️ Before replacing, READ the current `handleImport` and preserve any detail not shown above (e.g. exact progress-callback plumbing) — the current file is the source of truth for everything except the new failure case, `existingHashes`, and the skipped-alert block.

- [ ] **Step 4: Verify by building and running the real app** (swiftc recipe from CLAUDE.md), then: import a mix of one good JPEG and one fake `.jpg` (a renamed text file, e.g. created via `echo hi > /tmp/fake.jpg`); expect the good one in the tray and an alert naming `fake.jpg: Not a readable image`. Re-import the good JPEG; expect an "Already imported" alert and no new thumbnail.
- [ ] **Step 5: Run the FULL test suite** (UI change shouldn't break anything). Expected: all pass.
- [ ] **Step 6: Commit**

```bash
git add SmartFoto/Views/PhotoTrayView.swift
git commit -m "feat(import): alert listing skipped files and picker failures"
```

---

### Task 5: Book-setup coercion through undo (remove the only `editor.perform` bypass)

`coerceCoverAndPaperTypes()` in `BookSetupInspector.swift:151-157` mutates `document.project.spec` directly from an `onChange`, escaping the undo history. Move the logic to a testable `BookSpec` extension and call it INSIDE the size binding's existing `perform` block (one atomic undo step); delete the `onChange`.

**Files:**
- Modify: `SmartFoto/Model/BookSpec.swift` (add extension at end)
- Modify: `SmartFoto/Views/Inspector/BookSetupInspector.swift` (sizeBinding setter ~line 45; remove `.onChange` ~lines 74–76; remove `coerceCoverAndPaperTypes()` ~lines 151–157)
- Create: `SmartFotoTests/BookSpecCoercionTests.swift`

**Interfaces:**
- Produces: `mutating func BookSpec.coerceToSupportedOptions(catalog: BlurbCatalog = .shared)`.

- [ ] **Step 1: Write failing tests** — create `SmartFotoTests/BookSpecCoercionTests.swift` (catalog facts: `small-square-7x7` supports covers [softcover, hardcoverImageWrap]; `large-format-portrait-8x10` supports ONLY cover hardcoverImageWrap and paper proLine; `standard-portrait-8x10` supports all three covers):

```swift
import XCTest
@testable import SmartFoto

final class BookSpecCoercionTests: XCTestCase {

    private func spec(size: String, cover: CoverType, paper: PaperType) -> BookSpec {
        var s = BookSpec()
        s.blurbSizeID = size
        s.coverType = cover
        s.paperType = paper
        return s
    }

    func test_unsupportedCover_coercesToFirstSupported() {
        var s = spec(size: "small-square-7x7", cover: .hardcoverDustJacket, paper: .standard)
        s.coerceToSupportedOptions()
        XCTAssertEqual(s.coverType, .softcover)
        XCTAssertEqual(s.paperType, .standard)   // untouched, still supported
    }

    func test_unsupportedPaperAndCover_bothCoerce() {
        var s = spec(size: "large-format-portrait-8x10", cover: .softcover, paper: .standard)
        s.coerceToSupportedOptions()
        XCTAssertEqual(s.coverType, .hardcoverImageWrap)
        XCTAssertEqual(s.paperType, .proLine)
    }

    func test_supportedOptions_areLeftAlone() {
        var s = spec(size: "standard-portrait-8x10", cover: .hardcoverDustJacket, paper: .premiumLustre)
        s.coerceToSupportedOptions()
        XCTAssertEqual(s.coverType, .hardcoverDustJacket)
        XCTAssertEqual(s.paperType, .premiumLustre)
    }

    func test_unknownSizeID_leavesSpecUnchanged() {
        var s = spec(size: "no-such-size", cover: .hardcoverDustJacket, paper: .proLine)
        s.coerceToSupportedOptions()
        XCTAssertEqual(s.coverType, .hardcoverDustJacket)
        XCTAssertEqual(s.paperType, .proLine)
    }
}
```

  Note: if `BookSpec()` has no parameterless init or fields differ, mirror how `DocumentEditorTests.swift:15` constructs `BookSpec()` — adjust the helper, not the assertions.

- [ ] **Step 2: Regenerate + verify compile failure**
  Run: `xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project SmartFoto.xcodeproj -scheme SmartFoto test -only-testing:SmartFotoTests/BookSpecCoercionTests`
  Expected: FAILS with `no member 'coerceToSupportedOptions'`.

- [ ] **Step 3: Implement** — at the end of `SmartFoto/Model/BookSpec.swift`:

```swift
// MARK: - Catalog coercion

extension BookSpec {
    /// Snaps `coverType`/`paperType` to values the current Blurb size supports
    /// (unknown size IDs leave the spec unchanged, matching the inspector's
    /// permissive picker fallback).
    mutating func coerceToSupportedOptions(catalog: BlurbCatalog = .shared) {
        guard let size = catalog.size(for: blurbSizeID) else { return }
        let covers = CoverType.allCases.filter { size.supportedCoverTypes.contains($0.rawValue) }
        if !covers.contains(coverType) { coverType = covers.first ?? .softcover }
        let papers = PaperType.allCases.filter { size.supportedPaperTypes.contains($0.rawValue) }
        if !papers.contains(paperType) { paperType = papers.first ?? .standard }
    }
}
```

- [ ] **Step 4: Run BookSpecCoercionTests only.** Expected: all 4 PASS.
- [ ] **Step 5: Rewire the inspector** — in `BookSetupInspector.swift`:

  5a. `sizeBinding` setter becomes one atomic undo step:

```swift
            set: { newID in
                editor.perform("Change Book Setup") {
                    document.project.spec.blurbSizeID = newID
                    document.project.spec.coerceToSupportedOptions()
                }
            }
```

  5b. Delete the `.onChange(of: document.project.spec.blurbSizeID) { … }` modifier on the Size picker.
  5c. Delete the now-unused `private func coerceCoverAndPaperTypes()`.

- [ ] **Step 6: Run the FULL suite + build the app** (swiftc recipe). In the running app: create a book at a standard size, pick "Large Format Portrait" size, confirm cover/paper snap to supported values; press ⌘Z once, confirm size AND cover/paper all revert together.
- [ ] **Step 7: Commit**

```bash
git add SmartFoto/Model/BookSpec.swift SmartFoto/Views/Inspector/BookSetupInspector.swift SmartFotoTests/BookSpecCoercionTests.swift
git commit -m "fix(undo): route book-setup coercion through editor.perform as one step"
```

---

### Task 6: Stop encoding the asset library on every undo comparison

`DocumentEditor.layoutChanged` (DocumentEditor.swift:97-101) JSON-encodes both full `BookProject`s — including every asset's persisted `featurePrint` float array — on every edit. Strip `assets` first: comparison intent is layout-only (import already sits outside the undo model), and this makes an assets-only mutation correctly record no undo step.

**Files:**
- Modify: `SmartFoto/Store/DocumentEditor.swift:97-101`
- Test: `SmartFotoTests/DocumentEditorTests.swift` (append)

- [ ] **Step 1: Write failing test** — append inside the existing `extension DocumentEditorTests`:

```swift
    func test_assetOnlyChange_recordsNoUndoStep() {
        let (editor, read) = makeEditor(projectWithSpreads(1))
        editor.perform("Import") {
            var p = read()
            p.assets = [Asset(originalFileName: "x.jpg", relativePath: "x",
                              thumbnailRelativePath: "xt", pixelWidth: 100, pixelHeight: 100)]
            editor.setForTest(p)
        }
        XCTAssertFalse(editor.canUndo)   // assets live outside the undo model
    }
```

- [ ] **Step 2: Run DocumentEditorTests only** (no xcodegen; no new file). Expected: the new test FAILS (`canUndo` is true — asset change was recorded).
- [ ] **Step 3: Implement** — replace `layoutChanged`:

```swift
    /// Layout equality via Codable encoding (BookProject is not Equatable).
    /// Assets are stripped first: they sit outside the undo model, and skipping
    /// them avoids re-encoding every featurePrint vector on each edit.
    private static func layoutChanged(_ a: BookProject, _ b: BookProject) -> Bool {
        var la = a; la.assets = []
        var lb = b; lb.assets = []
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        return (try? enc.encode(la)) != (try? enc.encode(lb))
    }
```

- [ ] **Step 4: Run DocumentEditorTests only.** Expected: all PASS (incl. `test_undo_preservesAssetsImportedAfterSnapshot`).
- [ ] **Step 5: Commit**

```bash
git add SmartFoto/Store/DocumentEditor.swift SmartFotoTests/DocumentEditorTests.swift
git commit -m "perf(undo): exclude assets from layout-change comparison"
```

---

### Task 7: Final verification

- [ ] **Step 1: Full test suite** — `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project SmartFoto.xcodeproj -scheme SmartFoto test`. Expected: 0 failures (~185 tests).
- [ ] **Step 2: Build + launch the real app** with the swiftc recipe from CLAUDE.md; confirm it launches (`pgrep -f SmartFoto.app`).
- [ ] **Step 3: End-to-end import smoke test** in the running app: import photos including one EXIF-rotated portrait phone photo if available; confirm tray thumbnail orientation, DPI readout plausibility, no crash; confirm working tree is clean (`git status`) and history is one commit per task.
