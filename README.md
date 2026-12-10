# SmartFoto

A native macOS app for making photo books that are ready to upload to Blurb. Built with
SwiftUI on a document-based architecture (`DocumentGroup` + `FileDocument`).

You pick a Blurb size, cover type and paper; import photos; let **Auto Build** choose and
lay them out (or place them by hand on layout templates); check print quality in a soft
proof; and export the two PDF/X-3 files Blurb asks for: the interior pages and the cover.

All photo analysis runs on the Mac (Vision). Nothing is uploaded anywhere.

---

## What it does

| Area | What works today |
|------|------------------|
| Book setup | 7 Blurb formats (`Resources/BlurbSizes.json`), soft/hard/dust-jacket covers, paper types, page-count rules |
| Import | ImageIO import with EXIF orientation, content-hash duplicate skipping, an alert that lists skipped files and why; photos are memory-mapped, not copied into RAM |
| Photo analysis | Sharpness, faces and face quality, saliency/focal point, Vision aesthetics, feature prints. Runs at import and is stored on each `Asset` (`PhotoAnalyzer.analysisVersion`) |
| Auto Build | Near-duplicate grouping, quality gate, chronological scenes, a page-budget planner with varied and hero layouts, smart crops, the best photo on an empty front cover, a review sheet where skipped photos can be brought back |
| Editing | Spread canvas with drag and drop, pan/zoom crop, layout switching, book-wide page spacing, spread filmstrip, per-photo effective DPI, undo/redo for every edit |
| Export | Soft proof (resolution and safe-margin checks), PDF/X-3 interior + cover PDFs with spine and wrap geometry, run in the background with progress; photos are embedded at 300 DPI print resolution |

Open work and known caveats are in [`ROADMAP.md`](ROADMAP.md).

---

## Build and run

| Tool | Version | Install |
|------|---------|---------|
| Xcode | developed on 27.1 | Mac App Store |
| macOS | 14 Sonoma or later (deployment target) | |
| XcodeGen | 2.40+ | `brew install xcodegen` |

```bash
xcodegen generate          # SmartFoto.xcodeproj is generated from project.yml (git-ignored)
open SmartFoto.xcodeproj   # scheme "SmartFoto", destination "My Mac", ⌘R

scripts/test.sh            # full test suite (retries the known flaky test-host error)
scripts/test.sh ExportTests  # one test class
```

Rerun `xcodegen generate` after adding or removing any source file.

---

## Project structure

```
smartfoto/
├── project.yml            XcodeGen spec (the .xcodeproj is generated)
├── scripts/test.sh        xcodegen + xcodebuild test, with retry for flaky test-host errors
├── SmartFoto/
│   ├── SmartFotoApp.swift DocumentGroup entry point; Edit-menu undo/redo
│   ├── Info.plist         Hand-maintained: declares the com.smartfoto.project UTType
│   ├── Resources/         BlurbSizes.json (Blurb format catalog)
│   ├── Catalog/           BlurbCatalog: loads the format catalog
│   ├── Model/             Codable value types: BookProject, BookSpec, Spread, Page,
│   │                      PhotoFrame, LayoutTemplate, Asset, PageSpacing, …
│   ├── Store/             SmartFotoDocument (package read/write), AssetImporter,
│   │                      DocumentEditor (snapshot undo/redo)
│   ├── AI/                PhotoAnalyzer, PhotoScoring, DuplicateGrouper,
│   │                      ChronologicalGrouper, AutoLayoutPlanner, SmartCrop,
│   │                      AutoBuildService (pipeline orchestration)
│   ├── Canvas/            SpreadCanvasView, FrameView, CanvasGeometry (crop maths
│   │                      shared with export), AssetImageProvider
│   ├── Export/            PDFExporter (interior + cover), CoverGeometry (spine/wrap),
│   │                      ExportPreflight, PDFXConformance
│   └── Views/             ProjectWindow and its panels, sheets and inspectors
├── SmartFotoTests/        XCTest unit tests (model, geometry, AI, import, export, memory)
└── docs/archive/          Finished implementation plans and design specs (history)
```

### The `.smartfoto` package format

A `.smartfoto` document is a macOS file package (a folder shown as one file) with the
`com.smartfoto.project` UTI, conforming to `com.apple.package`:

```
MyBook.smartfoto/
  book.json                JSON-encoded BookProject (the whole model)
  Assets/
    <uuid>_<filename>      Full-resolution originals, as imported
  Thumbnails/
    <uuid>_thumb.jpg       400-px JPEG thumbnails
```

Older documents must keep opening: new model fields are added as optionals (`nil` in old
files) with a computed default, for example `BookProject.pageSpacing` / `spacing`.
