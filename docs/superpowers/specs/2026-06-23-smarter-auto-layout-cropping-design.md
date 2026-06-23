# Smarter Auto-Layout & Cropping — Design

**Date:** 2026-06-23
**Status:** Approved (design); pending spec review → implementation plan
**Goal:** Make auto-built books look professionally laid out: photos sit in slots that
match their orientation, and they are cropped to keep faces/subjects in frame — closing
the largest "pro vs amateur" quality gap versus SmartAlbums.

## Problem

Today's auto-builder has two quality leaks:

1. **Templates are chosen by photo count only** (`LayoutTemplate.template(forPhotoCount:)`),
   so a portrait photo can land in a wide slot.
2. **Photos fill slots with aspect-fill + centered crop** (`PhotoTransform.identity`), so
   overflow is cut from the center — heads and edge subjects get chopped.

The on-device analysis added at import (faces, attention saliency) is currently reduced to
*aggregate* scalars; the per-photo focal information needed for smart cropping is discarded.

## Goals / Non-Goals

**Goals**
- Orientation-aware layout across the full 1–16 photos-per-page range.
- Face/saliency-aware cropping that keeps subjects in frame, with the image always fully
  covering its slot (no letterboxing).
- Hero feel preserved: the best-scored photo gets the most prominent slot.
- Pure, TDD-able layout/crop logic; no canvas changes (existing `PhotoTransform` pipeline
  renders the result).
- Backward compatible: existing books and assets keep working; new data is optional.

**Non-Goals (this effort)**
- Two-page full-bleed hero spreads (`Spread` stores `leftPage`/`rightPage` separately — a
  cross-page photo is a separate architectural effort).
- Re-authoring the entire template library by hand (combinatorially infeasible — see Approach).
- A user-facing "re-analyze old photos" action (tracked separately; old assets simply fall
  back to center crop until rebuilt).

## Approach (chosen: Hybrid)

Full 1–16 orientation coverage cannot be hand-authored (an 8-photo page has 2⁸ orientation
patterns). So:

- **Counts 1–4 → curated orientation-variant templates.** Hand-authored variants (all-portrait,
  all-landscape, balanced mixes) tagged with an orientation signature; selected by best fit to
  the page's photo orientations *given the book's page aspect*. This is where the eye lingers and
  authoring is tractable.
- **Counts 5–16 → procedural "justified rows" engine.** Photos are packed into rows scaled to a
  shared height, each slot's width proportional to that photo's true aspect ratio, normalized to
  fill the page (à la Google Photos / Flickr justified rows). Every photo lands in a slot matching
  its own shape → near-zero crop, any count, any orientation mix.
- **Smart crop** layers on top of both: each placed photo gets a clamped `PhotoTransform` that
  centers the crop on its focal point.

Approaches considered and rejected: *curated-only* (can't cover 5–16; mismatches persist) and
*procedural-everything* (uniform row look, loses bespoke hero polish for the common small pages).

## Architecture

All testable logic is pure value-type code in `AI/`, mirroring the existing pipeline (PhotoMetrics
→ scoring → grouping → planner). Vision and rendering stay thin. **No canvas changes** — the
canvas already renders any `PhotoTransform`.

### New pure modules
- `AI/PhotoOrientation.swift` — `enum Orientation { portrait, landscape, square }`;
  `orientation(forAspect:)`; `slotAspect(rect:pageAspect:)` (a slot's true aspect = rect ratio ×
  page aspect); helpers to derive a page's orientation signature.
- `AI/SmartCrop.swift` — `transform(focalPoint:imageAspect:slotAspect:) -> PhotoTransform`.
- `AI/JustifiedRowsLayout.swift` — `slots(aspects:[Double], pageAspect:Double) -> [CGRect]`
  (normalized, tiling the page).

### Modified
- `Model/Asset.swift` — add `var focalPoint: CGPoint?` (normalized 0–1, top-left origin),
  optional → backward-compatible `Codable`.
- `AI/PhotoAnalyzer.swift` — compute focal point in `analyze` (area-weighted face centroid →
  saliency centroid → nil); surface it from `Output` and `analyzeForImport`. Convert Vision's
  bottom-left normalized coords to top-left.
- `Store/AssetImporter.swift` — persist `focalPoint` on the imported `Asset`.
- `Model/LayoutTemplate.swift` — add curated orientation variants for counts 1–4, each with an
  orientation signature; add `template(forPhotoCount:photoOrientations:pageAspect:)` selection that
  scores variants and picks the best fit.
- `AI/AutoLayoutPlanner.swift` — `makePage` and `plan` gain a `pageAspect` parameter. `makePage`:
  count ≤ 4 → curated variant selection; count 5–16 → `JustifiedRowsLayout`; then photo→slot
  assignment and smart-crop transforms.
- `AI/AutoBuildService.swift` — pass the book's page aspect (from `BookProject` trim size) into
  `plan`.

## Data Flow

```
Import (off-main):
  bytes → PhotoAnalyzer.analyze → metrics + featurePrint + FOCAL POINT
        → persist qualityScore, featurePrint, focalPoint on Asset

Auto Build:
  assets → score/dedupe/quality/cluster (unchanged)
        → AutoLayoutPlanner.plan(scenes, coverSpread, options, PAGE ASPECT)
             per page:
               photos + orientations + pageAspect
                 → (count ≤ 4) select curated orientation variant
                   (count 5–16) JustifiedRowsLayout.slots(aspects, pageAspect)
                 → assign photos to slots (hero → most prominent; rest minimize crop)
                 → SmartCrop.transform(focalPoint, imageAspect, slotAspect) per frame
             → Page with frames + transforms
        → spreads → review sheet → apply (unchanged)
```

## Component Contracts

**`PhotoOrientation`** — given an aspect ratio, classify portrait/landscape/square (with a small
square dead-band). `slotAspect(rect:pageAspect:)` returns a slot's real width/height ratio.

**`SmartCrop.transform`** — aspect-fills the slot, then offsets so `focalPoint` maps toward slot
center, then clamps (reusing the model's existing `clampedTransform`) so the image fully covers the
slot. `focalPoint == nil` → `.identity`. Output is a normal `PhotoTransform`; the user can still
adjust it afterward.

**`JustifiedRowsLayout.slots`** — partitions photos into rows (greedy toward a target row aspect
derived from `pageAspect`), scales each row to fill page width, normalizes row heights to fill page
height. Returns normalized, non-overlapping rects that tile the page, one per photo, each with an
aspect close to its photo's aspect.

**Template variant selection** — among curated variants for the count, score each by how well its
slot orientations (given `pageAspect`) match the page's sorted photo orientations; pick the best.
Assignment then places the best-scored photo in the largest slot and the rest to minimize total
aspect mismatch (exhaustive for ≤4 photos).

## Error Handling & Edge Cases

- Unknown pixel dimensions (0×0) → treat as landscape.
- Missing/`nil` page aspect → fall back to the current book's trim ratio (default size).
- 1-photo procedural page → single full-bleed slot.
- Focal point at an extreme edge → clamping preserves full slot coverage.
- **Risk:** orientation derived from `pixelWidth/pixelHeight` may ignore EXIF rotation on some
  cameras. Mitigation: validate against rotated samples; if wrong, read EXIF orientation at import
  and store the display orientation.

## Backward Compatibility

`focalPoint` is optional and decodes as `nil` for older projects → center crop (today's behavior).
Existing books are untouched until rebuilt. No migration step. A future "re-analyze" action can
backfill focal points (out of scope here).

## Testing Strategy (TDD)

Pure-function unit tests:
- `PhotoOrientation.orientation(forAspect:)` boundaries incl. square dead-band; `slotAspect`.
- `SmartCrop.transform`: focal point pulls the crop toward it; result always covers the slot
  (clamped); `nil` → `.identity`; extreme focal points stay covered.
- `JustifiedRowsLayout.slots`: rects tile the page (union ≈ full, no overlap), count matches input,
  per-slot aspect ≈ photo aspect (bounded crop), all rects in 0–1, for counts 5–16 and mixed
  orientations.
- Variant selection + assignment: picks the matching-signature variant; assignment minimizes total
  crop and keeps the hero photo in the most prominent slot.

Integration / manual:
- Focal-point extraction from real images (Vision) — compile + spot check.
- Live verification on the 593-photo album: portraits land in tall slots; faces are not cut; dense
  pages use justified rows; hero photos remain prominent.

## Milestones (for the implementation plan)

- **A — Focal point data:** `Asset.focalPoint`; `PhotoAnalyzer` computes & surfaces it;
  `AssetImporter` persists it. (Integration; compile + a focal-extraction spot check.)
- **B — Pure geometry stages:** `PhotoOrientation`, `SmartCrop`, `JustifiedRowsLayout` with full
  unit tests. (TDD.)
- **C — Curated 1–4 variants + selection:** new templates + orientation-signature selection +
  assignment, unit-tested. (TDD.)
- **D — Procedural 5–16 + assignment:** wire `JustifiedRowsLayout` into `makePage`. (TDD.)
- **E — Planner/service wiring + live verify:** thread `pageAspect`; apply smart crop on auto-build
  and manual drops; live check on a real album.

Each milestone is its own PR via the established branch flow (subagent-driven, two-stage review).
