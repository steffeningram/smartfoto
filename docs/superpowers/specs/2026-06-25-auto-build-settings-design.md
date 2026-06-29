# Auto Build Settings & Single-Pass Analysis — Design

**Date:** 2026-06-25
**Status:** Approved

## Goal

Two improvements to the AI book builder:

1. **Single analysis (messaging fix).** Per-photo Vision analysis already runs
   exactly once — at import — and is persisted on each `Asset`. Auto Build reuses
   it. The only problem is the Auto Build overlay is labelled *"Analyzing photos…"*,
   which makes it look like a redundant second pass. Fix the label and document the
   invariant that the pipeline must never re-run Vision on already-analyzed assets.

2. **Auto Build settings sheet.** Before generating spreads, let the user adjust how
   the book is built: which page densities to use, how many pages to aim for, how
   aggressively to drop near-duplicates (with live feedback), and the overall photo
   order.

## Background (current behavior, verified)

- `AssetImporter.importAssets(analyze: true)` runs `PhotoAnalyzer.analyzeForImport`
  per photo at import and persists `qualityScore`, `featurePrint`, and `focalPoint`
  on each `Asset` (off the main thread; `ImportProgressView` shows progress).
- `ProjectWindow.runAutoBuild` calls `AutoBuildService.buildSuggestion(for:)` with a
  hard-coded `AutoLayoutOptions.default`. While running it shows an overlay labelled
  `"Analyzing photos…"`.
- `AutoBuildService.runPipeline` *prefers* the persisted `asset.qualityScore` /
  `featurePrint`; it only re-analyzes assets that lack them (legacy projects). The
  build-time work is therefore: duplicate grouping → scene clustering → layout
  planning. No redundant per-photo Vision pass for freshly imported photos.
- `AutoLayoutOptions` today: `maxPhotosPerPage = 4`, `minInteriorSpreads = 10`,
  `minQualityScore = 0.25`, `sceneGapSeconds = 1800`, `duplicateDistanceThreshold = 0.35`.
- `AutoLayoutPlanner.pageSizesForScene` draws page sizes from a fixed palette
  `[3,2,4,2,1,3]` capped at `maxPerPage`, so **no page ever exceeds 4 photos** and
  the procedural `JustifiedRows` / `Page.customFrameRects` path (built for 5–16) is
  dormant at runtime.

## Part 1 — Single analysis (messaging fix only)

- Change the Auto Build overlay text in `ProjectWindow` from `"Analyzing photos…"`
  to **"Composing your book…"**.
- Add a comment at the top of `AutoBuildService.runPipeline` stating the invariant:
  the pipeline consumes persisted analysis (`qualityScore` / `featurePrint` /
  `focalPoint`) and must only fall back to `analyzer.analyze` for assets missing it
  (legacy projects) — it must never re-analyze already-analyzed assets.
- No behavior change; user verifies.

## Part 2 — Auto Build settings sheet

### Flow

`Auto Build` toolbar button → present **`AutoBuildSettingsView`** sheet → user adjusts
controls → **Build** → existing `AutoBuildSuggestionView` review sheet → apply.
A **Cancel** dismisses without building.

The sheet shows a **live summary line**: `≈ N photos · ~ P pages`, recomputed as the
duplicate slider and target move.

### Controls

1. **Photos per page** — a row of toggle chips for allowed page sizes drawn from
   `[1, 2, 3, 4, 6, 9, 12, 16]` (multi-select). At least one must stay selected. The
   selected set is the "vocabulary" the planner mixes, so a single book can have hero
   pages (1) and dense pages (e.g. 9, 16). Default selection: `[1, 2, 3, 4]`
   (matches today's behavior). Selecting any size > 4 activates the procedural
   `JustifiedRows` layout path.

2. **Target page count** — a stepper/slider. **Page count is the primary goal**: the
   planner picks from the allowed sizes to land as close to the target as possible —
   denser pages when there are many kept photos, sparser when few. Floored at the
   Blurb minimum (`minInteriorSpreads` → ~20 pages). Default: a sensible value
   derived from kept-photo count and the default page sizes.

3. **Duplicate sensitivity** — a live slider bound to `duplicateDistanceThreshold`.
   Sliding **right** = more aggressive (higher threshold → more near-duplicates
   collapsed → fewer photos). Sliding **left** = keep more. Moving it recomputes the
   kept-photo count instantly from the **persisted** feature prints (no
   re-analysis) and updates the summary line. Range and default centered on today's
   `0.35`.

4. **Sort = overall book order** — a segmented control `Date · Name · Quality`:
   - **Date** (default): keep the current capture-date scene grouping.
   - **Name**: order all kept photos by `originalFileName`, laid out as one flat
     sorted sequence (no date scenes).
   - **Quality**: order all kept photos by descending `qualityScore`, flat sequence.

### Architecture

**`AutoLayoutOptions`** (in `PhotoMetrics.swift`) gains:
- `allowedPageSizes: [Int]` — sorted, deduplicated, non-empty; default `[1, 2, 3, 4]`.
- `targetPageCount: Int?` — nil keeps current floor-only behavior.
- `sortOrder: BookSortOrder` — new enum `{ case date, name, quality }`; default `.date`.
- Keeps `duplicateDistanceThreshold` (the slider binds here), `minInteriorSpreads`,
  `minQualityScore`, `sceneGapSeconds`.
- `maxPhotosPerPage` becomes a derived computed property `allowedPageSizes.max() ?? 1`
  (no longer a stored knob) to preserve existing call sites.

**`AutoLayoutPlanner`**:
- `pageSizesForScene` is reworked to draw sizes from `allowedPageSizes` (instead of
  the fixed `[3,2,4,2,1,3]` palette) while still summing to the scene's photo count.
- A book-level page budget is allocated across scenes proportional to each scene's
  kept-photo count to approximate `targetPageCount`; per scene, page sizes are chosen
  from `allowedPageSizes` to meet that scene's page budget and consume its photos.
  When target and allowed sizes conflict, **page count wins** (density is adjusted
  within the allowed vocabulary; pages are padded to the floor if too few).
- The existing `makePage(from:pageAspect:)` already routes 1–4 to curated orientation
  templates and 5–16 to `JustifiedRows` + `customFrameRects`, so larger allowed sizes
  light up that path with no rendering changes.

**`AutoBuildService`**:
- Applies `sortOrder` before grouping: `.date` → existing `ChronologicalGrouper`
  scenes; `.name` / `.quality` → a single sequence sorted by the chosen key, passed to
  the planner as one scene (no date clustering).
- `buildSuggestion` accepts the full `AutoLayoutOptions` (already threaded) — the
  caller now supplies user choices instead of `.default`.

**Live duplicate preview**:
- Add a pure helper (e.g. `DuplicateGrouper.keptCount(count:score:distance:threshold:)`
  or reuse the existing `dedupe` result's kept count) that computes the kept-photo
  count for a given threshold from persisted feature prints. Callable from the sheet;
  debounced and run off-main for large albums so dragging stays smooth.

**Views**:
- New `SmartFoto/Views/AutoBuildSettingsView.swift`.
- `ProjectWindow` gains state for the settings sheet and the chosen options; the Auto
  Build button presents the settings sheet; **Build** triggers the existing async
  `buildSuggestion(options:)` path and the overlay (now "Composing your book…").

### Testing

- Planner honors `allowedPageSizes` (only sizes from the set appear; sizes > 4 produce
  procedural pages with `customFrameRects`).
- Planner approximates `targetPageCount`, and page count wins under conflict
  (e.g. many photos + only `[1]` allowed still distributes without dropping photos;
  few photos + high target pads to the floor).
- `sortOrder`: `.name` and `.quality` produce a flat correctly-ordered sequence;
  `.date` preserves chronological scene grouping.
- Live kept-count helper equals the pipeline's actual dedup kept count for the same
  threshold.
- `AutoLayoutOptions` backward compatibility: derived `maxPhotosPerPage` matches
  `max(allowedPageSizes)`; existing call sites compile and behave as before with the
  default options.

### Process

Implementation is done by the newest **Sonnet** (subagent per task); planning, review,
and verification are done by **Opus**.

## Out of scope (YAGNI)

- Precomputing duplicate groups at import (build-time dedup is fast and depends on the
  live threshold setting).
- Per-scene / within-scene sort controls (overall book order only).
- Exposing scene-gap and quality-threshold as sheet controls (kept as
  `AutoLayoutOptions` defaults for now).
