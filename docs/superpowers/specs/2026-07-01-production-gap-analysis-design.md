# SmartFoto — Production Gap Analysis & Roadmap

**Date:** 2026-07-01
**Scope decisions (from brainstorming):**
- **Target:** Polished personal/pro tool — *not* Mac App Store. App Store sandbox/review
  compliance, full localization, and store-grade VoiceOver certification are **de-scoped**.
- **Delivery:** This roadmap first; then implement the highest-priority slice.
- **Print target:** Blurb now, but avoid hard-coding Blurb assumptions so a second
  print service can slot in later.
- **Text:** Adding/editing text (titles, captions, cover text) is **out of scope for now**
  by explicit user decision. `TextElement` rendering stays; no authoring UI is planned.

The goal is **bulletproof workflows, intuitive UX/UI, and no data loss** — the bar for a
tool the user relies on to produce real, print-ready books.

---

## 1. What the app does today (verified against code)

Happy path, end to end:

1. **New document** → `NewBookSheet`: pick Blurb size / cover type / paper. Seeds the
   minimum spreads. (`SmartFotoApp` → `DocumentGroup`, `SmartFotoDocument`, `BookSpec`.)
2. **Import** photos in the sidebar (`PhotoTrayView` → `AssetImporter`). On-device Vision
   analysis runs *at import* (`PhotoAnalyzer`): sharpness, faces, saliency, feature-print,
   focal point — persisted on `Asset` so Auto Build needs no re-analysis.
3. **Auto Build** (`AutoBuildSettingsView` → `AutoBuildService`): dedupe → quality gate →
   scene cluster → `AutoLayoutPlanner` → reviewable `AutoBuildSuggestion` → apply.
   *Or* **manual** drag-drop of tray photos onto template frames.
4. **Edit spreads** (`SpreadCanvasView`): template cycling (↑/↓), pan/zoom a photo,
   per-photo effective-DPI readout, add/duplicate/delete spreads in the filmstrip.
5. **Soft Proof** (`ExportPreflight` → `SoftProofView`): resolution / safe-margin checks.
6. **Export** PDF/X-3 (`PDFExporter`): interior `-pages.pdf` + `-cover.pdf`, two-file
   Blurb upload workflow, background-threaded with per-page progress.

This is a real M0–M6 core with a genuine on-device AI pipeline and print-grade export.

---

## 2. Prioritized gaps

Effort key: **S** ≈ <1 day · **M** ≈ 1–3 days · **L** ≈ multi-day.

### P0 — Production blockers (risk lost work; or block a complete book)

| # | Gap | Why it blocks | Effort |
|---|-----|--------------|--------|
| **P0-1** | **Undo/redo** across every edit (placement, crop/zoom, template change, add/dup/delete spread, reorder, Auto Build apply). No `UndoManager`/`registerUndo` exists anywhere today. | An editor with no undo is unshippable; one misclick loses work. Foundational — later edit features should be *born undoable*. | M–L |
| **P0-2** | **Non-destructive Auto Build + undoable apply.** `applyAutoBuild` does `spreads = plannedSpreads` wholesale, no recovery. | Wipes existing layout with no way back. (Folds into P0-1 once undo exists.) | S–M |
| **P0-3** | **Cover design surface (photo/background only, no text).** Front/spine/back cover is not editable today; only interior spreads are. | Blurb books require a cover; users can't set a cover image/background. | M |
| **P0-4** | **Import robustness** — report skipped/unreadable files instead of silent `continue`; verify HEIC + EXIF-orientation correctness in **full-res** export (thumbnails already apply transform); handle re-import/duplicate paths. | Silent data loss and wrong-rotated prints. | S–M |

### P1 — Perfect workflows & intuitive UX (the explicit goal)

| # | Gap | Effort |
|---|-----|--------|
| **P1-1** | **Selection-model & navigation clarity** — canvas placeholder says "select a spread in the *inspector*" but selection lives in the *filmstrip*; make filmstrip the obvious navigator; clearer active-page affordance. | S |
| **P1-2** | **Drag-to-reorder spreads** in the filmstrip (only add/dup/delete today). | S–M |
| **P1-3** | **Photo adjustments** — straighten/rotate, crop-ratio presets, and a **background color/fill UI** (`BackgroundFill` is model-only). | M |
| **P1-4** | **First-run & empty-state guidance** — welcome, guided New → Import → Auto Build → Export path, inline hints. | S–M |
| **P1-5** | **Auto Build review UX** — preview planned spreads as thumbnails, per-photo include/exclude, clearer "why dropped," merge-vs-replace choice. | M |
| **P1-6** | **Export/Blurb workflow polish** — presets, remember last location, clearer two-file explanation, post-export "Reveal in Finder" / Blurb-upload hint. | S |

### P2 — Hardening & scale

| # | Gap | Effort |
|---|-----|--------|
| **P2-1** | **Large-library memory** — all full-res blobs held in RAM (`pendingAssetData`); move to on-disk/lazy loading. | M–L |
| **P2-2** | **Distribution** — notarized DMG, Sparkle auto-update, crash reporting. | M |
| **P2-3** | **Print-color fidelity** — strict PDF/X XMP tag, ICC/soft-proof accuracy (known M6 caveat). | M |
| **P2-4** | **Basic accessibility & keyboard coverage** (not store-grade). | S–M |
| **P2-5** | **Multi-service seam** — abstract the Blurb-specific catalog/geometry so a second service can slot in later. | M |

### De-scoped (per "personal/pro tool")
Mac App Store sandbox/review compliance, full localization, exhaustive VoiceOver
certification, and (by user decision) **all text authoring**.

---

## 3. Recommended sequence

1. **P0-1 Undo/redo** (first slice) — foundational; makes P0-2, P0-3, P1-2, P1-3 born-undoable.
2. **P0-4 Import robustness** — cheap, removes a data-loss/rotation risk class.
3. **P0-3 Cover design** (photo/background) — completes "make a real book."
4. **P1 bundle** (P1-1, P1-2, P1-4, P1-6) — cheap, high-feel UX wins.
5. **P1-3 / P1-5** deeper edit + Auto Build review.
6. **P2** as needed for scale and distribution.

Each slice gets its own brainstorm → spec → implementation-plan cycle.
