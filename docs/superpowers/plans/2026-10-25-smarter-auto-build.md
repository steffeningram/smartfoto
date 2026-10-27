# Smarter Auto Build Implementation Plan

> Executed inline (user preference, overrides CLAUDE.md's subagent rule); design calls made by Claude. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** Make Auto Build produce a book a person would actually keep. Duplicate detection must drop repeats, not whole scenes. The planner has to hit the requested page count with varied layouts and no mid-book blank pages. The quality signal must pick the best shot of a burst. Auto Build's layout settings must be remembered and must explain what's possible.

**Tech Stack:** Swift/SwiftUI (macOS 14 target, Vision aesthetics on macOS 15+), XCTest, Xcode MCP.

## Evidence (measured 2026-10-25 on real photos, before writing this plan)

Measured with the app's own analysis/planner code on real folders: `~/Downloads/Highlights` (593 wedding photos), `~/Pictures/Lesley and John` (350), `Aida 2022` (150), `Schwarzwald April 2022` (292), `Halloween2024` (197). The scripts are in the session scratchpad (`calib/`). Pairs were judged by eye on contact sheets.

**Duplicates.** Feature prints are unit vectors (768-d), so the L2 distance between two prints ranges from 0 to 2.
- Distance band, by eye: <0.30 is the same moment (e.g. a repeated group shot). 0.30–0.36 is a near-repeat (same pose, different expression). 0.37+ is a different shot of the same scene (new framing or zoom), which a book should keep. So the 0.35 default is right *for a pair*.
- Grouping is single-linkage (union-find), so groups **chain**:

  | threshold | single-linkage: kept / largest group | complete-linkage: kept / largest group |
  |---|---|---|
  | 0.35 | 565 / 3 (one group's widest pair is 0.40) | 567 / 3 |
  | 0.45 | 515 / 15 | 529 / 4 |
  | 0.50 | 452 / 27 | 491 / 7 |
  | 0.60 (slider max) | **264 / 208** | 381 / 15 |

  At the slider's maximum, 208 photos from the wedding set collapse into one "duplicate" and 329 are dropped.
- The drop reason says "Duplicate of a better shot" but doesn't name the kept shot. There is no way to keep a dropped photo.

**Quality score.**
- `sharpness` is a Laplacian variance over a 64 px downsample. On the wedding set its lowest-ranked photos are excellent shallow-depth-of-field detail shots (suit, cupcake, handkerchief).
- A region-based variant at 256 px also fails: bokeh detail shots scored ≈0.006–0.02, while motion-blurred dance shots scored ≈0.02–0.036.
- Vision's `VNCalculateImageAestheticsScoresRequest` (macOS 15+) ranks correctly: blurred dance shots −0.97…−0.52, detail shots +0.48…+0.73, typical +0.6…+0.9. It is a better ranking signal, but not reliable enough to *drop* photos (it also marks down an artistic silhouette).
- `isUtility` flags shoe, suit and belt detail shots, so it must **not** be used to drop photos.
- Within a burst (e.g. 90–94), today's score differences are noise; aesthetics separates them (0.70–0.85).

**Planner** (real dates, `AutoLayoutOptions` defaults otherwise):

| set / settings | pages | blank pages | layout mix | same template as previous page |
|---|---|---|---|---|
| wedding, sizes 1–4, target 200 | 202 | 2 | 191 × 3-up | 194 / 202 |
| wedding, sizes 1–4,6,9, target 80 | 82 | 1 | 40 × 6, 39 × 9 | 37 |
| Lesley, sizes 1–4,6,9,12, target 60 | **68** | **5** | 55 × 6-up | 50 |
| Lesley, sizes 1–4, no target | 148 | 3 | varied | 26 |

- The target-page path uses `distribute`, which repeats one size: no heroes and no variety, although the sheet promises "heroes and grids in the same book".
- Each scene starts a new spread, so an odd page count leaves a blank right page mid-book.
- Per-scene `max(1, round(share))` overshoots the target.
- An infeasible target (wedding, 593 photos, max 4 per page ⇒ ≥149 pages) silently does nothing, and the sheet doesn't say why.

## Design decisions

1. **Complete-linkage** duplicate grouping. A photo joins a group only if it's within the threshold of *every* member. The sensitivity UI becomes named levels calibrated from the bands above: Off, Exact repeats (0.25), Near-repeats (0.35, default), Similar shots (0.45).
2. **Analysis v2** (`Asset.analysisVersion = 2`). It persists `aestheticScore` (−1…1, macOS 15+) and `faceQuality` (best face's capture quality).
   - When aesthetics exists, the composite is 0.45·aesthetic + 0.20·sharpness + 0.15·face + 0.10·focus + 0.10·resolution. It falls back to the v1 formula on macOS 14 or when the score is missing.
   - The gate stays lenient (0.25).
   - Burst picking adds face capture quality as a tiebreak.
   - Auto Build re-analyses outdated assets from their thumbnails and saves the results when the build is applied. It is not a second pass every time.
3. **Planner v2:**
   - The page budget is allocated across scenes by largest remainder, so the sum is exact. Each scene gets at least ⌈n/max⌉ pages and at most n/min pages, rounded to an even count where possible so scenes start on a new spread.
   - Pages flow continuously. Blank pages appear only as end padding.
   - Within a scene, standout photos get hero (single-photo) pages when size 1 is allowed. Standout means the top ≈12% by score, as long as the page budget can still be met.
   - The remaining pages get varied sizes near the ideal, never the same size twice in a row when another feasible size exists.
   - Consecutive pages with the same photo count rotate among templates whose orientation match ties for best.
   - The book order is unchanged.
4. **Cover:** an empty front cover gets the best-scoring photo with a smart crop. It can be turned off.
5. **Layout settings:**
   - Auto Build settings are saved per document (`BookProject.autoBuildSettings`, optional and Codable, tolerant of missing keys).
   - The sheet shows the feasible page range for the chosen sizes and clamps the target to it.
   - It shows the duplicate count with the named level.
   - It has toggles for heroes and the cover photo.
6. **Review:** a dropped duplicate shows the kept photo it duplicates. Any dropped photo can be ticked "Include". Building with includes re-plans without Vision.
7. **(Stretch) Book spacing:** margin/gutter presets for the whole book. This is cross-cutting (`Page.normalizedSlotRect` has no project context, and procedural rects are stored already inset), so decide after 1–6.

## Global Constraints

- Branch `feat/smarter-auto-build` off `main`.
- Build/test with the Xcode MCP; `xcodegen generate` after adding files, then close and reopen the workspace.
- Old documents must keep opening. New `Asset`/`BookProject` fields are optional and decoded with `decodeIfPresent`.
- No photo is ever silently dropped. Every imported photo ends up placed or listed with a reason.
- Book order (date/name/quality) is preserved by the planner.

---

### Task 1: Complete-linkage duplicate grouping + named levels
- [x] Test: chain a–b–c where d(a,b), d(b,c) are below the threshold and d(a,c) is above it ⇒ two groups, not one.
- [x] Test: the dropped item's `keptRepresentative` is a member of its own group.
- [x] `DuplicateGrouper.dedupe`: collect sub-threshold pairs, sort ascending, and merge two groups only if every cross pair is below the threshold. The representative is the best score (with a tiebreak closure).
- [x] `DuplicateSensitivity` enum (off/exact/near/similar → threshold). The settings sheet uses a segmented picker.
- [x] Drop reason: "Similar to <kept file name>" (keep the kept id on the suggestion).

### Task 2: Analysis v2 (aesthetics + face quality)
- [x] `Asset` gains `aestheticScore: Double?`, `faceQuality: Double?`, `analysisVersion: Int?`. Codable round-trip test, plus an old-JSON decode test.
- [x] `PhotoMetrics` gains optional `aesthetic`. `PhotoScoring.composite` v2 with tests (aesthetic dominates ordering when present; v1 unchanged when absent).
- [x] `PhotoAnalyzer.analyze` runs aesthetics (`#available(macOS 15)`) and face capture quality in the same handler.
- [x] Importer persists the new fields with `analysisVersion = 2`.
- [x] `AutoBuildService` re-analyses assets with `analysisVersion < 2` from thumbnails and returns the refreshed analysis on the suggestion. `applyAutoBuild` writes it inside the same undo step.

### Task 3: Planner v2
- [x] Tests (each first fails on today's code):
  - The target is hit exactly when feasible, across several scenes with odd sizes.
  - No blank page before the last photo page.
  - Target mode mixes ≥3 sizes for a 60-photo scene with sizes 1–4.
  - The top photo of a scene lands on a single-photo page.
  - No two consecutive equal-count pages share a template when an alternative exists.
  - Book order is preserved.
  - An infeasible target is clamped to the minimum feasible count.
- [x] `AutoLayoutPlanner.feasiblePageRange(photoCount:allowedSizes:)`.
- [x] Budget allocation (largest remainder, even preference), `sceneLayout` (heroes + varied sizes), continuous pagination, template rotation.
- [x] Re-measure on the real sets (target 60/80/200) and record the results here.

### Task 4: Best photo on the cover
- [x] Test: an empty front cover gets the highest-scored photo with a smart crop. A non-empty cover is untouched. The option off ⇒ untouched.
- [x] `AutoLayoutOptions.fillCover` (default true), implemented in `plan`.

### Task 5: Layout settings sheet
- [x] `AutoBuildPreferences` (Codable, tolerant decode) on `BookProject`, with tests.
- [x] The sheet seeds from the saved preferences and saves them on Build (inside the Auto Build undo step).
  - It shows the feasible range, clamps the target, and has the named duplicate levels and the hero/cover toggles.

### Task 6: Review sheet — kept counterpart + include anyway
- [x] `AutoBuildService.buildSuggestion(…, forcedIncludes:)`. Test: a forced duplicate or low-quality photo is placed.
- [x] The review sheet shows the kept counterpart thumbnail, has "Include" toggles, and "Build Book" re-plans when any are ticked.

### Task 7: Book spacing presets
- [x] Decided to do it, with no migration needed. The inset rules are deterministic (page edge gets the margin, interior edge gets half the gutter; full bleed stays at 0/1), so stored rects are re-spaced when they are used.
- [x] `PageSpacing` (Tight / Normal / Airy) on `BookProject.pageSpacing` (`nil` = Normal). `Page.normalizedSlotRect(_:spacing:)` takes a **required** spacing, so every call site (canvas, previews, preflight, export, planner crops) must pass the book's.
- [x] Inspector "Layout" section (undoable). Tests: every template stays on the page without overlaps at every spacing, and the photo's position on the exported PDF matches the airy margin.

## Results (2026-10-27)

All seven tasks are done on `feat/smarter-auto-build`. The full suite passes: **250/250** via the Xcode MCP.

**Duplicates** (wedding set, 593 photos; Lesley, 350):

| level | kept (wedding) | largest group | kept (Lesley) |
|---|---|---|---|
| Off | 593 | 1 | 350 |
| Repeats (0.25) | 585 | 2 | 348 |
| Near-repeats (0.35, default) | 567 | 3 | 335 |
| Similar shots (0.45) | 529 | 4 | 307 |

The old slider maximum merged 208 photos into one group. Measuring all 175k pairs now takes 0.01 s (vDSP), so the settings preview is instant.

**Quality:**
- The wedding set's five best detail shots, which were ranked worst (1–5 of 593), now rank 8–56.
- Motion-blurred frames sink to the bottom.
- 0 of 593 curated wedding photos fall under the gate; in the consumer set, 2 of 350 do (a floor shot and a dark silhouette). Both are listed, and they can be included from the review.

**Planner** (same real sets and settings as the evidence table):

| set / settings | pages (before → after) | blank pages | same template as previous page |
|---|---|---|---|
| wedding, 1–4, target 200 | 202 → **200** | 2 → **0** | 194 → 34 |
| wedding, 1–4,6,9, target 80 | 82 → **80** | 1 → **0** | 37 → 46¹ |
| Lesley, 1–4,6,9,12, target 60 | 68 → **60** | 5 → **0** | 50 → 7 |
| Lesley, 1–4, target 200 | 202 → **200** | 2 → **0** | 190 → 5 |

¹ At an average of 7.4 photos per page most pages must be 9-ups. Those are procedural layouts that share one id but differ in shape.

**UI:** both sheets were rendered against a real 150-photo book via Xcode previews; screenshots were checked. Two fixes came out of that: middle-truncated file names, and the page range rounding.

**Not verified by hand:**
- Clicking through Auto Build in the running app. The screen was asleep, and Accessibility-driven clicks aren't available; the sheets were rendered via previews instead.
- The Inspector spacing control's look. Its geometry is covered by tests.

**Follow-ups (not done):**
- The template picker's thumbnails still draw at normal spacing.
- Hero pages only apply in target mode (the legacy no-target path keeps its first-photo hero).
- `isUtility` (screenshots/documents) is deliberately unused: it flags product/detail shots.
