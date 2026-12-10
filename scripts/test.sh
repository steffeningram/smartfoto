#!/usr/bin/env bash
# Run SmartFoto's XCTest suite from the shell.
#
#   scripts/test.sh                      # every test
#   scripts/test.sh ExportTests          # one class
#   scripts/test.sh ExportTests/testFoo  # one test
#
# Regenerates the Xcode project first (new .swift files need it), then runs
# xcodebuild test. The macOS test host sometimes fails to launch or connect
# (logs full of "Code=4097" / "synchronousRemoteObjectProxy" / "Process Instance
# Registry"; those lines also appear on passing runs, so they are hidden). A run
# that fails with no failing test and no compile error is that flaky launch and
# is retried, up to 3 attempts. Real failures are reported on the first run.
set -uo pipefail
cd "$(dirname "$0")/.."

xcodegen generate --quiet || exit 1

args=(-project SmartFoto.xcodeproj -scheme SmartFoto -destination 'platform=macOS')
for t in "$@"; do args+=("-only-testing:SmartFotoTests/$t"); done

log=$(mktemp -t smartfoto-test)
trap 'rm -f "$log"' EXIT

for attempt in 1 2 3; do
    # Print only errors, failing tests and the final summary.
    xcodebuild "${args[@]}" test 2>&1 | tee "$log" \
        | grep -E 'error:|Test Case .* failed|\*\* TEST' | grep -vE '\[Connection\]|iOSSimulator:|Code=4097'
    status=${PIPESTATUS[0]}
    grep -E 'Executed [0-9]+ test' "$log" | tail -1
    [ "$status" -eq 0 ] && exit 0
    if ! grep -qE 'Test Case .* failed|\.swift:[0-9]+:[0-9]+: error:' "$log"; then
        echo "--- flaky test-host connection (attempt $attempt/3), retrying" >&2
        continue
    fi
    exit "$status"
done
echo "--- test host still failing to connect after 3 attempts" >&2
exit 1
