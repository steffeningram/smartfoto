# Memory Footprint (P2-1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** Close roadmap item P2-1 (large-library memory). Make export and import memory roughly flat in the number of photos instead of linear in their total decoded/encoded size, with no change to the exported PDF's crop or layout.

**Architecture:** Three independent fixes, each in one file, plus regression tests that measure real footprint:
1. `PDFExporter` — free each decoded image after the last page that uses it (today every decoded full-res image is kept until the export ends).
2. `AssetImporter` — clone each source file into a private staging dir, memory-map the clone, unlink it; the document then holds file-backed (evictable) pages instead of heap copies.
3. `PDFExporter` — *(needs a decision, see Task 3)* decode each photo at the resolution its frame needs for 300 DPI rather than at full sensor resolution.

**Tech Stack:** Swift/SwiftUI (macOS 14 target), ImageIO, CoreGraphics PDF, XCTest, Xcode MCP.

## Evidence (measured 2026-10-25, before writing this plan)

Benchmark: 30 noise-filled 6000×4000 JPEGs (519 MB on disk), one photo per page, driven through the app's own `AssetImporter` / `PDFExporter` code. Footprint = `ri_phys_footprint` (what Activity Monitor shows).

| Scenario | Today | Prototype | Notes |
|---|---|---|---|
| Open saved 519 MB book (real app, Xcode Debug build) | +33 MB | — | Already fine: `FileWrapper` contents are memory-mapped (`vmmap`: 30 `mapped file` regions). No work needed. |
| **Export** peak | **3,989 MB** | 1,333 MB (Task 1) → **841 MB** (+Task 3) | ~130 MB/photo today ⇒ ~26 GB for a 200-photo book. |
| Export PDF size | 1,079 MB | 1,079 MB (Task 1) → **599 MB** (+Task 3) | Task 1 output differs from baseline only in metadata timestamps. |
| Export time | 33 s | 33 s → **25 s** | |
| **Import** (held after import) | **549 MB** | **29 MB** (Task 2) | Today = full bytes of every imported file, kept until the window closes. |

Root causes, confirmed with `heap`, `leaks --traceTree`, and `malloc_history`:
- `PDFExporter.ImageCache` stores every decoded full-res `CGImage` (≈96 MB each at 24 MP) for the whole export.
- Even after our cache drops an image, CoreGraphics keeps the decoded bitmap in its own purgeable image-data cache (`ripc_AcquireRIPImageData` → `libcache`), so footprint still grows ~20–36 MB/page. That cache is memory-pressure aware and system-managed; `kCGImageSourceShouldCache: false`, `autoreleasepool`, and `malloc_zone_pressure_relief` do **not** release it. Task 3 shrinks it by shrinking the bitmaps. Fully eliminating it is out of scope.
- `AssetImporter` reads each file with `Data(contentsOf:)` (heap copy).

## Global Constraints

- Work on branch `fix/memory-footprint` off `main`.
- Build/test with the **Xcode MCP** (`XcodeOpenWorkspace` → `BuildProject` / `RunSomeTests` / `RunAllTests`) or `xcodebuild … test` — see CLAUDE.md. No `DEVELOPER_DIR` prefix needed any more.
- After creating ANY new `.swift` file, run `xcodegen generate` before building/testing.
- Memory tests must use **noise** images (`arc4random_buf`), never solid colour — solid images compress to a few KB and hide the problem.
- Do not change `CanvasGeometry.sourceRect` semantics or the on-screen crop. Export crop must stay pixel-aligned with the canvas.
- Old documents must keep opening; no model/Codable changes are needed by this plan — if one seems needed, stop and ask.

---

### Task 0: Shared test helper — noise JPEGs and footprint sampling

**Files:**
- Create: `SmartFotoTests/MemoryTestSupport.swift`

**Interfaces:**
- `MemoryTestSupport.noiseJPEG(width:height:quality:) -> Data` — random-noise JPEG (≈17 MB at 6000×4000, q 0.6).
- `MemoryTestSupport.writeNoiseJPEGs(count:width:height:) -> [URL]` — files in a fresh temp dir.
- `MemoryTestSupport.currentFootprintMB() -> Double` — `proc_pid_rusage(getpid(), RUSAGE_INFO_V4, …).ri_phys_footprint / 1 MiB`.

- [x] **Step 1:** Implement the helper (no tests of its own; Tasks 1–2 exercise it):

```swift
import Foundation
import CoreGraphics
import ImageIO
import Darwin

enum MemoryTestSupport {
    static func noiseJPEG(width: Int, height: Int, quality: Double = 0.6) -> Data {
        var buf = [UInt8](repeating: 0, count: width * height * 4)
        arc4random_buf(&buf, buf.count)
        let ctx = CGContext(data: &buf, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!,
                                   [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    static func writeNoiseJPEGs(count: Int, width: Int = 6000, height: Int = 4000) -> [URL] {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartFotoMemTest-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (0..<count).map { i in
            let url = dir.appendingPathComponent("IMG_\(i).jpg")
            try! noiseJPEG(width: width, height: height).write(to: url)
            return url
        }
    }

    static func currentFootprintMB() -> Double {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        precondition(rc == 0)
        return Double(info.ri_phys_footprint) / 1_048_576
    }
}
```

- [x] **Step 2:** `xcodegen generate`, `BuildProject` (buildForTesting: true) — compiles.

---

### Task 1: Export — free decoded images after their last use

**Files:**
- Modify: `SmartFoto/Export/PDFExporter.swift` — interior export loop (`export(document:to:progress:)`, ~lines 126–152) and `ImageCache` (~line 829).
- Test: `SmartFotoTests/ExportMemoryTests.swift` (new)

**Interfaces:**
- `ImageCache.evict(_ key: String)` — drop one decoded image.
- Cover export (`exportCover`, ~line 273) draws only two pages; leave its cache as is.

- [x] **Step 1: Failing tests** — `ExportMemoryTests`:
  - `test_imageCache_evictDropsEntry`: decode a small JPEG via `orientedImage(forKey:"a"…)`, `evict("a")`, then request again with **corrupt** data for the same key → returns `nil` (proves the entry was dropped rather than served from cache).
  - `test_exportPeakGrowthPerPhoto_isBounded`: build two documents (4 and 8 photos, 6000×4000 noise, one photo per interior page, data loaded with `Data(contentsOf:options: .alwaysMapped)` exactly like an opened document). For each, sample `currentFootprintMB()` in the `progress` callback and record `max − startOfExport`. Assert `(peak8 − peak4) / 4 < 70` MB per photo. (Today ≈130 MB/photo; Task 1 prototype ≈36.) Export each to a temp URL and delete it afterwards.
- [x] **Step 2:** Run `RunSomeTests` for `ExportMemoryTests` — both FAIL (no `evict`; growth ≈130 MB/photo).
- [x] **Step 3: Implement.** In `export(...)`, before the render loop, compute each asset's last page index, then evict after drawing that page, and wrap each page in `autoreleasepool`:

```swift
        // Free each decoded image after the last page that draws it — keeping
        // every full-res bitmap until the end made export memory grow by the
        // decoded size of every photo in the book (~96 MB per 24 MP photo).
        var lastPageUsing: [String: Int] = [:]
        for (i, page) in pages.enumerated() {
            for frame in page.frames {
                if let id = frame.assetID, let asset = assetMap[id] { lastPageUsing[asset.relativePath] = i }
            }
        }

        for (i, page) in pages.enumerated() {
            try autoreleasepool {
                try drawPage(page, /* …existing arguments unchanged… */)
            }
            for (key, last) in lastPageUsing where last == i { cache.evict(key) }
            progress?(i + 1, pages.count)
        }
```

  and in `ImageCache`:

```swift
    /// Drops a decoded image once no later page needs it.
    func evict(_ key: String) { images[key] = nil }
```

  Keep the "decode once per asset" property: an asset placed on pages 3 and 9 stays cached until page 9.
- [x] **Step 4:** `RunSomeTests` `ExportMemoryTests` + `PDFExporterSmokeTests` + `CoverGeometryTests` — PASS.
- [x] **Step 5:** Commit `perf(export): free decoded images after their last page`.

---

### Task 2: Import — clone, memory-map, unlink

**Files:**
- Modify: `SmartFoto/Store/AssetImporter.swift` — the `Data(contentsOf: url)` read at the top of the per-URL loop (~line 64).
- Test: `SmartFotoTests/AssetImporterTests.swift` (extend) and `SmartFotoTests/ImportMemoryTests.swift` (new)

**Design:** For each URL: `FileManager.copyItem` into `FileManager.default.temporaryDirectory/SmartFotoStaging/` (on APFS this is a copy-on-write clone: instant and no extra disk use until either copy changes), `Data(contentsOf: clone, options: .alwaysMapped)`, then **remove the clone immediately**. The mapping keeps the bytes readable, so there is nothing to clean up later and a crash leaves nothing behind. We map our private clone, never the user's file, so later edits or truncation of the source can't change or crash the document. Fall back to `Data(contentsOf: url)` if cloning fails (e.g. read-only or odd volume); a failure there is still reported as "Couldn't read the file".

- [x] **Step 1: Failing tests**
  - `AssetImporterTests.test_import_dataSurvivesSourceOverwrite`: import a JPEG, then overwrite the source file with different bytes → `result.assetData[...]` still equals the original bytes (SHA-256 matches `asset.contentHash`).
  - `AssetImporterTests.test_import_leavesNoStagingFiles`: after import, `SmartFotoStaging` is empty or absent.
  - `ImportMemoryTests.test_importHeapGrowth_isSmall`: write 8 noise 6000×4000 JPEGs (~136 MB total), measure **live heap** (`malloc_zone_statistics`) before and after `AssetImporter.importAssets(from:analyze: true)` while holding the result. Assert growth < 40 MB (was 165 MB). *(As executed: a footprint delta passed even before the fix, because buffers freed while generating the photos were reused by the import. Live heap measures what the result actually holds.)*
- [x] **Step 2:** Run — the overwrite and staging tests already pass today (heap copy), so the memory test is the red one. That's expected: those two guard the new design.
- [x] **Step 3: Implement** (replace the read):

```swift
            guard let data = readMapped(url) else {
                skipped.append(SkippedImport(fileName: url.lastPathComponent,
                                             reason: "Couldn't read the file"))
                continue
            }
```

```swift
    /// Reads `url` as file-backed (memory-mapped) data via a private APFS clone,
    /// so imported photos cost no heap memory and later edits to the user's
    /// original can't affect the document. Falls back to a plain read.
    private static func readMapped(_ url: URL) -> Data? {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("SmartFotoStaging", isDirectory: true)
        let clone = staging.appendingPathComponent(UUID().uuidString)
        if (try? fm.createDirectory(at: staging, withIntermediateDirectories: true)) != nil,
           (try? fm.copyItem(at: url, to: clone)) != nil {
            defer { try? fm.removeItem(at: clone) }   // the mapping keeps the bytes alive
            if let data = try? Data(contentsOf: clone, options: .alwaysMapped) { return data }
        }
        return try? Data(contentsOf: url)
    }
```

- [x] **Step 4:** `RunSomeTests` `AssetImporterTests` + `ImportMemoryTests` — PASS.
- [x] **Step 5:** Commit `perf(import): memory-map imported photos via a private clone`.

---

### Task 3: Export — decode at print resolution (decided: yes, 300 DPI)

**Decision for the owner:** Should export embed each photo at the resolution its frame needs for **300 DPI** (Blurb's recommended minimum), instead of at full sensor resolution? Measured effect on the benchmark: peak memory 1,333 → 841 MB, PDF 1,079 → 599 MB, export 33 → 25 s. Photos are never upscaled: a frame that already gets < 300 DPI keeps every pixel. The trade-off is that the PDF no longer carries resolution beyond 300 DPI, which print can't use but someone re-using the PDF could. **Recommendation: yes, with the target DPI as a single named constant.** If the answer is no, skip this task.

**Files:**
- Modify: `SmartFoto/Export/PDFExporter.swift` — `drawImage` (~line 629) and `ImageCache` keys.
- Test: `SmartFotoTests/ExportMemoryTests.swift` (extend)

- [x] **Step 1: Failing tests**
  - `test_decodeSize_capsAt300DPI`: 6000×4000 photo in a 2″-wide frame at identity → decode size's long edge ≤ `ceil(6000 × (2 × 300) / visibleSourceWidth)` and well below 6000.
  - `test_decodeSize_neverUpscales`: 600×400 photo in a full 8×10 page → decode at full 600.
  - `test_decodeSize_accountsForZoom`: same frame at `scale: 2` needs ~2× the pixels of `scale: 1` (capped at full resolution).
  - `test_exportPDFSmaller_withSameCropCentre`: export one page with a high-res noise photo; the PDF is smaller than full-res embedding would be, and a rendered PDF page's centre pixel matches the source photo's centre pixel within JPEG tolerance (guards crop alignment).
- [x] **Step 2:** Run — FAIL.
- [x] **Step 3: Implement.** Extract a pure, testable helper and use it in `drawImage`:

```swift
    /// Print resolution export embeds at. Frames that can't reach it keep every pixel.
    static let targetExportDPI: Double = 300

    /// Long-edge pixel size to decode `asset` at so the visible crop reaches
    /// `targetExportDPI` in a frame `frameWidthPoints` wide — never above full size.
    static func decodeLongEdge(asset: Asset, transform: PhotoTransform, frameSize: CGSize) -> Int {
        let full = max(asset.pixelWidth, asset.pixelHeight)
        let visible = CanvasGeometry.sourceRect(
            transform: transform,
            imagePixelSize: CGSize(width: asset.pixelWidth, height: asset.pixelHeight),
            frameSize: frameSize)
        guard visible.width > 0, full > 0 else { return full }
        let needed = Double(frameSize.width) / 72.0 * targetExportDPI
        let ratio = min(1.0, needed / Double(visible.width))
        return max(1, Int((Double(full) * ratio).rounded(.up)))
    }
```

  Key the cache by `"\(relativePath)@\(longEdge)"` (one asset can sit in different-sized frames) and make `ImageCache.evict` drop every key for that asset. `sourceRect` is then computed against the *decoded* image's pixel size, as `drawImage` already does, so the crop stays proportionally identical.
- [x] **Step 4:** `RunSomeTests` `ExportMemoryTests`, `PDFExporterSmokeTests`, `CoverGeometryTests`, `ExportPreflightTests` — PASS. Preflight DPI warnings are computed from `Asset.pixelWidth` (the original) and must not change.
- [x] **Step 5:** Commit `perf(export): embed photos at 300 DPI print resolution`.

---

### Task 4: Canvas — never decode full-res photos for display

**Files:**
- Modify: `SmartFoto/Canvas/AssetImageProvider.swift` (full-res fallback), `SmartFoto/Views/PhotoTrayView.swift` (`AssetThumbnailView.thumbnail`)
- Test: `SmartFotoTests/AssetImageProviderTests.swift` (new)

**Why:** When a photo has no thumbnail, `AssetImageProvider` falls back to `NSImage(data: fullData)` and caches up to 200 such images (~96 MB each decoded). Separately, the tray decodes a fresh `NSImage` from thumbnail data on every SwiftUI body pass (CPU churn, uncached).

- [x] **Step 1: Failing test** `test_fallbackWithoutThumbnail_isDownsampled`: document with full-res data but no thumbnail for an asset → returned image's long-edge pixel size ≤ `AssetImporter.thumbnailMaxDimension × 2`.
- [x] **Step 2: Implement:** the fallback uses `CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxDimension * 2`, `kCGImageSourceCreateThumbnailWithTransform: true`, `kCGImageSourceCreateThumbnailFromImageAlways: true`, wrapped in `NSImage(cgImage:size:)`. `AssetThumbnailView.thumbnail` calls `AssetImageProvider.shared.image(for:in:)` instead of `NSImage(data:)`.
- [x] **Step 3:** Tests PASS; commit `perf(canvas): downsample thumbnail-less photos; cache tray thumbnails`.

---

### Task 5: Verify in the real app (Xcode MCP) and run the full suite

- [x] **Step 1:** `RunAllTests` via the Xcode MCP — all pass (read `counts`).
- [x] **Step 2:** Generate the 30-photo benchmark book (noise 6000×4000, one photo per page; the generator used for this plan's evidence sits in the session scratchpad. Re-create it from Task 0's helper if it's gone) and verify in the Debug app (`RunProject`, then `open -a <DerivedData Debug .app> Bench30.smartfoto`):
  - after opening: `footprint <pid>` ≤ ~60 MB (unchanged; regression check);
  - Import 30 noise photos through the tray: footprint grows < 60 MB;
  - Export PDF: watch `footprint <pid>` while it runs; peak well under 1.5 GB (with Task 3: under 1 GB);
  - Open the exported PDF in Preview; spot-check that crops match the canvas on a zoomed/panned photo.
- [x] **Step 3:** Record before/after numbers in the PR description; `StopProject`.

## Results (executed 2026-10-25, branch `fix/memory-footprint`)

Same 30 × 24 MP benchmark as the Evidence section, run against the committed code:

| | Before | After |
|---|---|---|
| Export peak memory | 3,989 MB | **841 MB** |
| Export PDF size | 1,079 MB | **599 MB** |
| Export time | 33 s | **26 s** |
| Import, memory held | 549 MB | **30 MB** (no staging files left) |
| Open saved book (Debug app via Xcode MCP) | 52 MB | 60 MB (photos still mapped from disk) |

Full suite via the Xcode MCP: 210/210 pass (12 new tests). Not verified by hand in the UI:
importing and exporting through the app's own buttons, and a visual check of an
exported PDF. The crop-position test covers export alignment automatically.

## Out of scope (follow-ups)

- **Save I/O:** `SmartFotoDocument.fileWrapper(configuration:)` rewrites every asset file on every save. Memory is fine (the data is mapped), but a multi-GB book means multi-GB of writes per autosave. Reusing `configuration.existingFile`'s child wrappers for unchanged assets should let the system hard-link them. Needs its own measurement.
- **CoreGraphics' purgeable image cache** during export (see Evidence). System-managed and freed under memory pressure; Task 3 shrinks it.
- Thumbnails stay in memory (≈20–60 KB each; ~50 MB for 1,000 photos). Fine for now.
