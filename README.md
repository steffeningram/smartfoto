# SmartFoto

A native macOS photo-book creation app focused on producing Blurb-ready books. Built with SwiftUI and a document-based architecture using `DocumentGroup` + `FileDocument`.

SmartFoto lets you arrange your photos into beautifully designed photo books and export them in the exact format required by Blurb's print-on-demand service. You choose a Blurb book size, cover type, and paper stock; import your photos; lay them out on spreads using pre-built templates; and export a print-ready PDF/X file.

The interactive spread canvas (M4) and PDF/X-3 export (M5) are implemented. Remaining work is polish and cover/spine support (M6) plus the longer-term AI-assisted photo selection and auto-layout.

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
| M4 | Done | Interactive spread canvas (SpreadCanvasView, drag/drop, pan/zoom, templates, guides) |
| M5 | Done | PDF/X-3 export for Blurb upload (PDFExporter, preflight, export UI) |
| M6 | In progress | Cover/spine PDF + spine-width calc done; remaining: strict PDF/X XMP tag, async export, onboarding, notarized DMG |
| AI | Future | AI-assisted photo selection and auto-layout |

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

Remaining work for future milestones is marked with `// TODO: M6` comments in the
source (e.g. cover/spine PDF in `PDFExporter`, async export off the main thread).

Key areas to build next:

- **Cover/spine PDF** (M6) — `PDFExporter` currently skips the cover spread; the
  cover needs spine-width calculation from page count and paper caliper plus its
  own bleed geometry.
- **PDF/X strictness** (M6) — inject the `GTS_PDFXVersion` XMP tag in a
  post-process so preflight tools report full PDF/X-3:2002 conformance rather than
  "candidate" (see caveats in `PDFXConformance.swift`).
- **Async export** (M6) — `PDFExporter.export` runs synchronously; move large books
  off the main thread with progress reporting.
- **`layFlat` paper type** — already defined in `PaperType`; add JSON entries to
  `BlurbSizes.json` once Blurb confirms dimensions.
- **AI assistance** (Future) — automatic photo selection and template auto-layout
  from a photo timeline, the longer-term headline feature.
