# SmartFoto — Project Instructions

Native macOS (14+) SwiftUI app that turns photos into Blurb-ready photo books. See
`README.md` for features and layout, `ROADMAP.md` for what's left.
Personal, machine-specific notes (photo-set paths) go in `CLAUDE.local.md` (git-ignored).

## Workflow
- **Work inline by default.** Run plan tasks yourself (TDD, commit per task). Use
  subagents only where they genuinely help, e.g. large independent tasks or a broad search.
- When a plan has a decision point, pick the recommended option, state the reasoning in
  one line, and proceed.
- Finished plans and specs live in `docs/archive/` as history. Where their headers ask for
  `superpowers:subagent-driven-development` or other old workflows, this file wins.
- Branch off `main` for any change. Commits: `type(scope): summary`, with types
  `feat` / `fix` / `perf` / `refactor` / `docs` / `build` / `chore` and scopes like
  `ai`, `ui`, `export`, `import`, `undo`, `canvas`, `layout`.
- Done means: `scripts/test.sh` passes, new behaviour has a test, and docs that describe
  it (README, ROADMAP, code comments) are still true.

## Architecture and rules that must hold
- **Model** (`Model/`) is plain `Codable` value types rooted at `BookProject`, saved as
  `book.json` in the `.smartfoto` package. Photos live beside it in `Assets/` and
  `Thumbnails/` and are held in `SmartFotoDocument.pendingAssetData` /
  `pendingThumbnailData` (memory-mapped, not heap copies).
- **Old documents must keep opening.** Add new model fields as optionals (`nil` in old
  files) with a computed default, like `BookProject.pageSpacing` / `spacing`. Never
  rename or remove a persisted field. `ModelCodableTests` covers round-trips.
- **Every user edit goes through `DocumentEditor`** (`editor.perform("Name") { … }`, or
  `beginInteraction` / `endInteraction` for drags) so it can be undone. Undo snapshots
  layout only; `project.assets` is never rolled back (import is outside undo).
- **The canvas crop and the exported crop must match.** Both come from
  `CanvasGeometry.frame(for:in:)` and `CanvasGeometry.sourceRect(…)`; don't compute crops
  anywhere else.
- **Photo analysis is stored on `Asset`** at import. If you change what `PhotoAnalyzer`
  computes, bump `PhotoAnalyzer.analysisVersion` so Auto Build re-analyses old photos.
- **AI code is pure where it can be.** Grouping, scoring and planning (`DuplicateGrouper`,
  `PhotoScoring`, `AutoLayoutPlanner`, …) take values and return values, and are tested
  without Vision. `AutoBuildService` is the only place that runs the pipeline, off the
  main thread, handing back a value-type `AutoBuildSuggestion`.
- **Export geometry is print-critical.** `CoverGeometry` (spine, wrap, flaps) and
  `PDFExporter` must stay in step with Blurb's published specs; change them only with
  tests that pin the numbers.

## Build and test
Xcode 27.1 is selected (`xcode-select -p`), so plain `xcodebuild`/`xcrun` work. XcodeGen is
from Homebrew. `SmartFoto.xcodeproj` is generated from `project.yml` and git-ignored.

Which tool for what:
- **Tests → `scripts/test.sh`** (all) or `scripts/test.sh ExportTests[/testName]`. It runs
  `xcodegen generate`, then `xcodebuild test`, prints only failures and the summary, and
  retries the known flaky test-host launch. Use this by default; it is what CI runs.
- **Run the app, read its console, render previews → Xcode MCP** (below).
- **Scratch programs over the app's code** (calibration, benchmarks) → `swiftc`, see
  "Calibrating AI features". Not for building the app itself: it bypasses `project.yml`.

New `.swift` files: a hook in `.claude/settings.json` runs `xcodegen generate` after every
`Write` of a `.swift` file. Without it you'd get `Cannot find '<Type>' in scope`. The
first test run after writing a test, before its implementation exists, is *expected* to
fail that way.

**Xcode MCP.** Open the project once per session and pass the returned
`workspaceIdentifier` to the other tools:
- `XcodeOpenWorkspace` with the absolute path of `SmartFoto.xcodeproj` in this repo.
- `BuildProject` returns structured errors. `RunSomeTests` / `RunAllTests` work too, but
  `RunAllTests` lists only 100 results: read `summary`/`counts`.
- `RunProject` → `GetConsoleOutput` → `StopProject`: launch the Debug build, read its logs,
  stop it. The Debug app is under
  `~/Library/Developer/Xcode/DerivedData/SmartFoto-*/Build/Products/Debug/SmartFoto.app`;
  open a document with `open -a <that .app> <file.smartfoto>`.
- After `xcodegen generate` (including the hook's) the open workspace loses its scheme
  and tools fail with `No active run context` / `The workspace has no schemes`. Fix:
  `XcodeCloseWorkspace`, then `XcodeOpenWorkspace`, and use the **new**
  `workspaceIdentifier`. If the scheme is still missing, close and reopen once more.

## Measuring memory
Measure, don't guess. Use the app's own code paths and the system tools:
- `footprint <pid>` — physical footprint (what Activity Monitor shows).
- `vmmap --summary <pid>` — by region; `mapped file` = memory-mapped photos (clean,
  evictable, not in the footprint); `MALLOC_LARGE` = heap buffers.
- `heap <pid>` / `heap --addresses=all <pid>` — live allocations by size.
- `leaks --outputGraph=g.memgraph <pid>` then `leaks --traceTree=<addr> g.memgraph` — who
  holds a block. Run with `MallocStackLogging=1` and use `malloc_history <pid> <addr>` for
  the allocation backtrace.
- In code: `proc_pid_rusage(getpid(), RUSAGE_INFO_V4, …)` → `ri_phys_footprint` /
  `ri_lifetime_max_phys_footprint` for peaks. For "how much does this result hold?" use
  live heap bytes (`malloc_zone_statistics(nil, &stats)` → `size_in_use`): footprint
  deltas are masked when the code under test reuses freed buffers. Helpers:
  `SmartFotoTests/MemoryTestSupport.swift`.
- Synthetic test photos must be noise (`arc4random_buf`), not solid colour: solid images
  compress to almost nothing and hide size-dependent problems.

## Calibrating AI features on real photos
Tune duplicate thresholds, scores and the planner on real photos, not synthetic ones.
The photo sets on this machine are listed in `CLAUDE.local.md`.
- Run the app's own code on them with a scratch `main.swift` compiled against every app
  source except the `@main` file:
  `swiftc -O main.swift $(find SmartFoto -name '*.swift' | grep -v "$(grep -rl '^@main' SmartFoto)")`.
- Judge results by eye: build contact sheets (CGContext → PNG) and Read them.
- To see a sheet with real data, add a temporary `#Preview` that loads a test `.smartfoto`
  package and use the Xcode MCP's `RenderPreview`. Remove it before committing.

## Inspecting the running UI
Use `screencapture -x <scratchpad>/shot.png` (or `-R x,y,w,h` for a region), then Read the
PNG. **Don't** use `osascript`/System Events to drive or read the UI: it fails with
`-25211` (no Accessibility permission) or `-1719`/`-1700`. Don't retry; screenshot instead.

## Reading code
grep for the symbol first, then Read a narrow range. The biggest files are
`Export/PDFExporter*.swift`, `Views/ProjectWindow*.swift`, `Canvas/SpreadCanvasView.swift`,
`Export/CoverGeometry.swift` and `Model/LayoutTemplate.swift`. Small AI files: read whole.
