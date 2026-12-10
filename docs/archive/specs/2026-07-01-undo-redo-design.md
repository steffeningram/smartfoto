# Undo/Redo — Design Spec (P0-1)

**Date:** 2026-07-01
**Parent roadmap:** `2026-07-01-production-gap-analysis-design.md`
**Slice:** P0-1 (first production-hardening slice)

## Goal

Give SmartFoto full, predictable **undo/redo** across all layout/editing operations,
wired to ⌘Z / ⇧⌘Z. Foundational: later edit features (cover design, photo adjustments,
spread reorder) must be born undoable by routing through the same mechanism. This also
resolves **P0-2** (destructive Auto Build apply) — apply becomes one undoable step.

## Approach: self-managed snapshot stack (Approach B)

The document is a value type (`SmartFotoDocument` → `BookProject`) edited through nested
`@Binding` writes. The undoable state — `project` layout (spreads, templates, transforms,
spec, background) — is lightweight metadata; heavy image bytes live in
`pendingAssetData`, *outside* `project`. Whole-`project` snapshots are therefore cheap and
bulletproof, so we keep our own undo/redo stacks rather than leaning on SwiftUI's
value-type `FileDocument` UndoManager integration.

Rejected: **A** (system `UndoManager`) — fiddly with the value-type doc + nested bindings,
harder to unit-test. **C** (fine-grained inverse ops) — most code, most bug-prone,
unjustified when snapshots are cheap.

## Component: `DocumentEditor` (reference type)

Owns the undo/redo history and is the single home for action naming + gesture coalescing.
Injected into the view tree via the SwiftUI environment; created in `ProjectWindow` with a
`Binding<SmartFotoDocument>`.

```
final class DocumentEditor: ObservableObject {
    // History (capped, e.g. 50 entries). Snapshots are BookProject layout only.
    private var undoStack: [BookProject]
    private var redoStack: [BookProject]

    // Discrete edits: snapshot current project, run mutate, push undo step.
    func perform(_ name: String, _ mutate: () -> Void)

    // Gesture coalescing: snapshot at begin, push ONE step at end iff changed.
    func beginInteraction()
    func endInteraction(_ name: String)

    func undo()
    func redo()
    var canUndo: Bool
    var canRedo: Bool
    var undoActionName: String?   // e.g. "Move Photo" → menu "Undo Move Photo"
    var redoActionName: String?
}
```

### The assets-preservation rule (key invariant)

Undo/redo restore **layout only** and **never mutate `project.assets`**. On restore, the
editor writes back the snapshot's `spreads`/`spec`/`background`/`texts` but keeps the
*current* `project.assets`. This decouples editing-undo from importing: undoing a layout
change can never drop photos imported afterward, and import stays outside the undo model.

### Coalescing

Pan and zoom already snapshot the transform at gesture start in `FrameView`
(`panStartTransform`/`zoomStartTransform`) with `onChanged`/`onEnded`. We call
`editor.beginInteraction()` on gesture start and `editor.endInteraction("Zoom Photo" /
"Move Photo")` on `onEnded` — yielding **one undo step per gesture, not per pixel**.
`endInteraction` is a no-op if the project is unchanged (e.g. a tap that started a gesture).

## Undoable scope

**Undoable** (route through `DocumentEditor`):

| Operation | Site | Action name |
|-----------|------|-------------|
| Place photo(s) onto frame | `SpreadCanvasView.assign` / `handlePhotoDrop` | "Place Photo" |
| Move / swap frame photo | `SpreadCanvasView` (frame-source drop) | "Move Photo" |
| Remove photo from page | `PhotoTrayView.handleRemoveDrop` | "Remove Photo" |
| Pan / zoom (coalesced) | `FrameView` gestures / `ProjectWindow.applyScrollZoom` | "Move Photo" / "Zoom Photo" |
| Reset zoom | `ProjectWindow.resetSelectedFrameZoom` | "Reset Crop" |
| Change template | `ProjectWindow.cycleTemplate` / `LayoutPickerBar` | "Change Layout" |
| Add / duplicate / delete spread | `SpreadFilmstripView` | "Add/Duplicate/Delete Spread" |
| Set page background | `BookSetupInspector` (new UI is P1-3; hook now) | "Change Background" |
| Change book setup (size/cover/paper) | `BookSetupInspector` | "Change Book Setup" |
| **Apply Auto Build** | `ProjectWindow.applyAutoBuild` | "Auto Build" |

**Not undoable (v1):** photo import (additive, low-regret, touches image-blob
dictionaries — excluded per decision); pure view state (`selectedSpreadIndex`,
`selectedFrameID`, `selectedPageSide`, navigation).

## Edit-menu wiring

`SmartFotoApp` adds `.commands { CommandGroup(replacing: .undoRedo) { … } }` bound to the
focused document's `DocumentEditor`: ⌘Z → `undo()`, ⇧⌘Z → `redo()`, with dynamic titles
("Undo Move Photo" / "Redo") and disabled state from `canUndo`/`canRedo`.

## Integration plan (call-site refactor)

The ~61 raw `document.project…` mutation sites collapse into the ~10 semantic operations
above. Each site changes from a direct binding write to an `editor.perform(name) { … }`
wrapper (or `begin/endInteraction` for gestures). Live gesture UI keeps using bindings for
responsiveness; only the *commit* goes through the editor. Selection/navigation writes are
left untouched.

## Testing (TDD)

`DocumentEditor` is a plain reference type with no UI/main-actor dependency, so it is
unit-testable directly:
- perform → undo restores prior layout; redo reapplies.
- redo stack cleared on a new edit after undo.
- assets-preservation: import between edits, then undo — assets intact.
- coalescing: begin + N mutations + end = exactly one undo step; end with no change = none.
- stack cap eviction.
- action-name propagation.
- Auto Build apply is a single undoable step that restores prior spreads.

Follow the project's TDD flow (write test → `xcodegen generate` → `xcodebuild test`).

## Non-goals

- Import/asset undo (deferred).
- Per-keystroke text undo (text authoring is de-scoped project-wide).
- Persisting undo history across app relaunch (in-memory only).

## Risks / notes

- **Snapshot cost:** `BookProject` holds no image bytes, so snapshots are small; cap the
  stack to bound memory regardless.
- **Binding vs. editor split:** gestures must commit through the editor on `onEnded`; a
  missed commit site = a silently non-undoable edit. The call-site table above is the
  checklist; tests assert coverage per operation.
