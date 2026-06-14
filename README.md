# SmartFoto

A native macOS photo-book creation app focused on producing Blurb-ready books. Built with SwiftUI and a document-based architecture using `DocumentGroup` + `FileDocument`.

SmartFoto lets you arrange your photos into beautifully designed photo books and export them in the exact format required by Blurb's print-on-demand service. You choose a Blurb book size, cover type, and paper stock; import your photos; lay them out on spreads using pre-built templates; and export a print-ready PDF/X file.

Future milestones will add an interactive spread canvas (M4) and PDF/X-3 export (M5).

---

## Build Instructions

### Prerequisites

| Tool | Version | Install |
|------|---------|---------|
| Xcode | 15 or later | Mac App Store |
| macOS | 14 Sonoma or later | System Preferences |
| XcodeGen | 2.40+ | `brew install xcodegen` |

### Steps

```bash
# 1. Clone the repo
git clone <repo-url>
cd smartfoto

# 2. Generate the Xcode project from project.yml
xcodegen generate

# 3. Open the generated project in Xcode
open SmartFoto.xcodeproj

# 4. Select the "SmartFoto" scheme, choose "My Mac" as the run destination
# 5. Press ⌘R to build and run
```

> The `.xcodeproj` is generated — do not commit it. It is listed in `.gitignore`.

---

## Current Status

| Milestone | Status | Description |
|-----------|--------|-------------|
| M0 | Done | Repo setup, project.yml, XcodeGen skeleton |
| M1 | Done | Core data model (BookProject, Spread, Page, Asset, …) |
| M2 | Done | Blurb catalog (BlurbSizes.json, BlurbCatalog) |
| M3 | Done | Document persistence (SmartFotoDocument, AssetImporter) |
| M4 | Pending | Interactive spread canvas (SpreadCanvasView, drag/drop, pan/zoom) |
| M5 | Pending | PDF/X-3 export for Blurb upload |

---

## Project Structure

```
smartfoto/
├── project.yml                          XcodeGen project spec
├── SmartFoto/
│   ├── SmartFotoApp.swift               @main entry point (DocumentGroup)
│   ├── Info.plist                       Bundle metadata + UTType declarations
│   ├── Resources/
│   │   └── BlurbSizes.json             Blurb format catalog (6 sizes)
│   ├── Catalog/
│   │   └── BlurbCatalog.swift          Singleton that loads BlurbSizes.json
│   ├── Model/
│   │   ├── BookProject.swift           Root Codable model (id, title, spec, spreads, assets)
│   │   ├── BookSpec.swift              Blurb size/cover/paper spec + page-count validation
│   │   ├── Spread.swift                Two-page spread (left + right Page)
│   │   ├── Page.swift                  Single page (templateID, frames, texts, background)
│   │   ├── LayoutTemplate.swift        Named frame-rect arrangements (CodableCGRect)
│   │   ├── PhotoFrame.swift            Photo slot with asset reference + PhotoTransform
│   │   ├── TextElement.swift           Floating text box (font, color, rect, alignment)
│   │   ├── Asset.swift                 Imported photo metadata + DPI helper
│   │   └── BackgroundFill.swift        Codable enum: .none | .color(hex:)
│   ├── Store/
│   │   ├── SmartFotoDocument.swift     FileDocument (.smartfoto package read/write)
│   │   └── AssetImporter.swift         Imports images via ImageIO, generates thumbnails
│   └── Views/
│       ├── ProjectWindow.swift         NavigationSplitView shell (sidebar/content/detail)
│       ├── PhotoTrayView.swift         Sidebar: asset grid + Import Photos button
│       ├── SpreadListView.swift        Content: spread list with page-count badge
│       ├── NewBookSheet.swift          Sheet: pick Blurb format and create book
│       └── Inspector/
│           └── BookSetupInspector.swift  Detail: size/cover/paper pickers + trim info
└── SmartFotoTests/
    └── ModelCodableTests.swift         Unit tests: Codable round-trips, DPI, catalog
```

### The `.smartfoto` Package Format

A `.smartfoto` file is a macOS file package (directory bundle) with the
`com.smartfoto.project` UTI, conforming to `com.apple.package`:

```
MyBook.smartfoto/
  book.json          JSON-encoded BookProject (root model)
  Assets/
    <uuid>.jpg       Full-resolution imported originals
  Thumbnails/
    <uuid>.jpg       256-px JPEG thumbnails (used by the photo tray)
```

---

## Extension Points

Every place that needs work in a future milestone is marked with a `// TODO: M4`
or `// TODO: M5` comment in the source.

Key extension points:

- **`SpreadCanvasView`** (M4) — interactive canvas using `Canvas` / `GeometryEffect`;
  replaces the placeholder in `SpreadListView`'s content pane. Photo frames will
  accept drag-and-drop from `PhotoTrayView` via `NSItemProvider` (UUID string).
- **`PhotoTransform`** (M4) — `scale`, `offsetX`, `offsetY`, `rotation` fields on
  `PhotoFrame` are wired to `CGAffineTransform` / `GeometryEffect` on the canvas.
- **Export/** (M5) — PDF/X-3 generation using `PDFKit` + `CGContext`; export
  controls appear in `BookSetupInspector`'s new Export section.
- **`layFlat` paper type** — already defined in `PaperType`; add JSON entries to
  `BlurbSizes.json` once Blurb confirms dimensions.
