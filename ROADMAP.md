# SmartFoto roadmap

Status of the production gap analysis
([`docs/archive/specs/2026-07-01-production-gap-analysis-design.md`](docs/archive/specs/2026-07-01-production-gap-analysis-design.md)),
checked against the code on 2026-12-10. Keep this file current when an item moves.

**Scope:** a polished personal/pro tool, not a Mac App Store app. Blurb first, without
hard-coding Blurb where a second print service would need to slot in. Text authoring is
out of scope by decision (`TextElement` is rendered but has no editing UI).

## Print correctness (do first)

| Item | Status |
|------|--------|
| **Cover spine and wrap sizes** | **Open, blocks real orders.** `CoverCaliperConstants` (paper thickness per page, hardcover board allowance, dust-jacket flap width) are estimates. Blurb's calculator is not reachable from scripts, so the numbers must be read from it by hand for a few page counts and pinned in `CoverGeometryTests`. Until then the soft proof shows the spine width as "approximate". |
| P2-3 PDF/X strictness | Open. No `GTS_PDFXVersion` XMP entry yet, so preflight tools may call the file a "PDF/X-3 candidate" (see `PDFXConformance.swift`). |
| Cover photos into the wrap area | Open. Full-bleed cover photos stop at the trim panel instead of reaching the wrap edge (`PDFExporter+Cover.swift`). |

## P0 — blockers

| # | Item | Status |
|---|------|--------|
| P0-1 | Undo/redo for every edit | Done (`DocumentEditor`) |
| P0-2 | Auto Build apply can be undone | Done (`editor.perform("Auto Build")`) |
| P0-3 | Cover design surface | Partly done: the cover spread (back + front) is edited like any spread and Auto Build puts the best photo on an empty front cover. No spine content or background colour yet. |
| P0-4 | Import robustness | Done (skipped-file alert, duplicate hashes, EXIF orientation) |

## P1 — workflows and UX

| # | Item | Status |
|---|------|--------|
| P1-1 | Selection and navigation clarity | Done (filmstrip is the navigator) |
| P1-2 | Drag to reorder spreads | Open |
| P1-3 | Photo adjustments (rotate, crop presets) and a background colour UI | Open (`BackgroundFill` is model-only) |
| P1-4 | First-run and empty-state guidance | Open |
| P1-5 | Auto Build review UX | Mostly done (planned spreads, bring skipped photos back). Open: merge with the existing layout instead of replacing it. |
| P1-6 | Export polish | Open: remember the last folder, "Reveal in Finder" after export |

## P2 — hardening and scale

| # | Item | Status |
|---|------|--------|
| P2-1 | Large-library memory | Done: memory-mapped import, freeing images during export, 300-DPI embedding, saves that reuse unchanged photo files |
| P2-2 | Distribution (notarized DMG, updates, crash reports) | Open |
| P2-4 | Basic accessibility and keyboard coverage | Open (no accessibility labels yet) |
| P2-5 | Seam for a second print service | Open |

## Engineering

| Item | Status |
|------|--------|
| CI | `.github/workflows/test.yml` runs `scripts/test.sh` on pushes to `main` and on PRs |
| Swift 6 language mode | Done, builds with zero warnings |
