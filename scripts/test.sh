#!/bin/sh
# Core + Services tests (fakes only; the real `security` and `claude` never run), then the app
# build. Any single test over 2 s is a defect: the slowest five are printed at the end.
set -eu
cd "$(dirname "$0")/.."
LOG="${TMPDIR:-/tmp}/ctm-swift-test.log"
swift test --package-path Packages/TokenMonitorCore 2>&1 | tee "$LOG" | grep -E "✘|error:|Test run with" || true
if grep -q "✘\|error:" "$LOG"; then echo "TESTS FAILED (full log: $LOG)"; exit 1; fi
echo "slowest tests:"
grep -E "^✔ Test .* passed after" "$LOG" | grep -v "Test run with" | sed -E 's/.*Test (.*) passed after ([0-9.]+) seconds.*/\2 \1/' | sort -rn | head -5
SLOW=$(grep -E "^✔ Test .* passed after" "$LOG" | grep -v "Test run with" | sed -E 's/.*passed after ([0-9.]+) seconds.*/\1/' | awk '$1 > 2.0' | wc -l | tr -d ' ')
if [ "$SLOW" != "0" ]; then echo "DEFECT: $SLOW test(s) over 2 s"; exit 1; fi
if [ "${SKIP_APP_BUILD:-0}" != "1" ]; then scripts/build.sh Debug; fi
