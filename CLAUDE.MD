# SmartFoto — Project Instructions

## Models
- **Coding:** newest Sonnet. **Planning:** Opus.

## Workflow
- **Always execute implementation plans subagent-driven** (superpowers:subagent-driven-development):
  a fresh subagent per task with two-stage review between tasks. Don't run plan tasks inline.

## Build, Test & Run

Xcode 27.1 is at `/Applications/Xcode.app` and `xcode-select -p` points at it, so
plain `xcodebuild`/`xcrun` work (no `DEVELOPER_DIR=` prefix needed). XcodeGen is
installed via Homebrew (`brew install xcodegen` if missing). `SmartFoto.xcodeproj` is
generated and gitignored — run `xcodegen generate` if it doesn't exist.

**Xcode MCP (preferred for build / test / run)** — the `xcode` MCP server drives the
real Xcode. Open the project once per session, then pass the returned
`workspaceIdentifier` to the other tools:
- `XcodeOpenWorkspace` with `/Users/steffeningram/Development/smartfoto/SmartFoto.xcodeproj`
- `BuildProject` — build; errors come back structured.
- `RunSomeTests` — run specific tests (fast; preferred while iterating).
  `RunAllTests` — full suite (198+ tests, ~1 min); its response lists up to 100
  results, so read `summary`/`counts` rather than the result list.
- `RunProject` → `GetConsoleOutput` → `StopProject` — launch the Debug build, read
  its logs, stop it. The Debug app lives under
  `~/Library/Developer/Xcode/DerivedData/SmartFoto-*/Build/Products/Debug/SmartFoto.app`;
  open a document in it with `open -a <that .app> <file.smartfoto>`.
- After `xcodegen generate` (new files) the open project loses its scheme and tools
  fail with `No active run context` / `The workspace has no schemes`. Fix:
  `XcodeCloseWorkspace` then `XcodeOpenWorkspace`, and use the **new**
  `workspaceIdentifier` it returns (the old one is invalid). If the scheme is still
  missing right after reopening, close/reopen once more.

**Fast iterate (no Xcode needed)** — compile with `swiftc` into a
hand-assembled `.app` bundle, then `open` it:
```bash
SDK=$(xcrun --sdk macosx --show-sdk-path)
APP=/tmp/SmartFoto.app; rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -sdk "$SDK" -target arm64-apple-macos14.0 -O $(find SmartFoto -name '*.swift') -o "$APP/Contents/MacOS/SmartFoto"
sed -e 's/\$(EXECUTABLE_NAME)/SmartFoto/g' -e 's/\$(DEVELOPMENT_LANGUAGE)/en/g' SmartFoto/Info.plist > "$APP/Contents/Info.plist"
cp SmartFoto/Resources/BlurbSizes.json "$APP/Contents/Resources/"
codesign --force --deep --sign - "$APP" && pkill -f SmartFoto.app; open "$APP"
```

**Run XCTest from the shell** (alternative to the MCP; best for full-suite runs and
CI-style logs):
```bash
xcodegen generate   # regenerates SmartFoto.xcodeproj (gitignored)
xcodebuild -project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS' test
# narrow: append -only-testing:SmartFotoTests/<ClassName>
```

**TDD notes:**
- After adding ANY new `.swift` file (impl OR test), run `xcodegen generate` BEFORE
  `xcodebuild test`; skipping it causes `Cannot find <Type> in scope`.
- The first `xcodebuild test` after writing a new test — before its impl exists —
  is *expected* to fail with `Cannot find '<Type>' in scope`. Write the impl, run
  `xcodegen generate`, re-run. Not a bug.
- `xcodebuild test` intermittently fails with `Code=4097 "connection to service
  named com.apple…"` / `Unable to get synchronousRemoteObjectProxy` / `re-register
  with Process Instance Registry`. This is a flaky simulator/test-host connection,
  NOT a real failure — just re-run (passes within 1–3 tries). Don't change code.

## Measuring memory
Measure, don't guess — use the app's own code paths and the system tools:
- `footprint <pid>` — the app's physical footprint (what Activity Monitor shows).
- `vmmap --summary <pid>` — by region; `mapped file` = memory-mapped photos
  (clean, evictable, not in the footprint); `MALLOC_LARGE` = heap buffers.
- `heap <pid>` / `heap --addresses=all <pid>` — live allocations by size.
- `leaks --outputGraph=g.memgraph <pid>` then `leaks --traceTree=<addr> g.memgraph`
  — who holds a block. Run the process with `MallocStackLogging=1` and use
  `malloc_history <pid> <addr>` for the allocation backtrace.
- In code: `proc_pid_rusage(getpid(), RUSAGE_INFO_V4, …)` → `ri_phys_footprint` /
  `ri_lifetime_max_phys_footprint` for in-process peak checks. For "how much does
  this result hold?" use live heap bytes (`malloc_zone_statistics(nil, &stats)` →
  `size_in_use`) instead: footprint deltas are masked when the code under test
  reuses buffers freed earlier in the test. Helpers: `SmartFotoTests/MemoryTestSupport.swift`.
- Synthetic test photos must be noise (`arc4random_buf`), not solid colour —
  solid images compress to almost nothing and hide size-dependent problems.

## Calibrating AI features on real photos
Tune duplicate thresholds, scores and the planner on real photos, not synthetic ones:
- `~/Downloads/Highlights` — 593 wedding JPGs with real bursts (the duplicate examples).
- `~/Pictures/Lesley and John/Output/Web`, `~/Pictures/Aida 2022`, `~/Pictures/Schwarzwald April 2022`
  — consumer sets.
- To run the app's own code on them, compile a scratch `main.swift` with every app source except
  the `@main` file: `swiftc -O main.swift $(find SmartFoto -name '*.swift' | grep -v "$(grep -rl '^@main' SmartFoto)")`.
- Judge results by eye: build contact sheets (CGContext → PNG) and Read them.
- To see a sheet with real data, add a temporary `#Preview` that loads a test `.smartfoto`
  package and use the Xcode MCP's `RenderPreview`. Remove it before committing.

## Inspecting the running UI
Use `screencapture -x /tmp/foo.png` (full screen, or `-R x,y,w,h` for a region),
then Read the PNG. **Avoid** `osascript`/System Events window queries to drive or
read the UI — they repeatedly fail with `-25211` (no Accessibility permission),
`-1719`/`-1700` (invalid index / can't coerce). Don't retry them; screenshot instead.

## Large files — read targeted ranges, don't re-read whole
grep the symbol/line first, then Read with a narrow offset/limit:
- `SmartFoto/Export/PDFExporter.swift` (~40KB) — largest, re-read most often.
- `SmartFoto/Views/ProjectWindow.swift` (~28KB) — re-read dozens of times in feature work.
- `SmartFoto/Canvas/SpreadCanvasView.swift` (~21KB) — heavily edited.
- Others: `Model/LayoutTemplate.swift` (~19KB), `Export/CoverGeometry.swift` (~21KB),
  `Canvas/CanvasGeometry.swift` (~15KB).
- Small AI-pipeline files (`AI/Asset.swift`, `PhotoAnalyzer.swift`,
  `AutoLayoutPlanner.swift`, `AutoBuildService.swift`) — read the whole small file
  once rather than many partial offset Reads.

<!-- headroom:learn:start -->
## Headroom Learned Patterns
*Auto-generated by `headroom learn` on 2026-07-01 — do not edit manually*

### Git / Gitignored paths
*~900 tokens/session saved*
These are **gitignored** — don't `git add` them (it errors, wasting a retry): `SmartFoto.xcodeproj` (regenerated by `xcodegen generate`) and everything under `.superpowers/sdd/` (task briefs/reports/diffs). Commit only the real source under `SmartFoto/` and `SmartFotoTests/`. Use `-f` only if you genuinely must force-add.

### Build, Test & Run
*~500 tokens/session saved*
Reading the repo root as a file fails: `Read /Users/steffeningram/Dev/smartfoto` → `EISDIR`. To list the tree use `find SmartFoto -name '*.swift' | sort` (or Glob), not Read on a directory.

<!-- headroom:learn:end -->
