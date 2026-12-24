#!/bin/zsh
# Every unit test, split over several processes. Usage: scripts/test-fast.sh [ClassNamePattern]
# Builds the test bundle once, runs the test classes in parallel groups, then the Performance* classes on their own:
# those assert wall-clock times, so other tests running beside them would make them unreliable.
# With a pattern (a regular expression, e.g. 'SmartBox|Detection') only matching classes run.
set -euo pipefail
cd "$(dirname "$0")/.."
PATTERN="${1:-.}"
JOBS="${JOBS:-4}"
# Several agents may build here at once: hold one of the 3 build slots run.sh uses while building and testing.
SLOT=""; OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"; [[ -n "$SLOT" ]] && rmdir "$SLOT" 2>/dev/null || true' EXIT
for _ in {1..2400}; do
  for n in 1 2 3; do mkdir "/tmp/bitlathe-build-slot-$n" 2>/dev/null && SLOT="/tmp/bitlathe-build-slot-$n" && break 2; done
  sleep 0.5
done
if ! swift build --build-tests > "$OUT/build" 2>&1; then
  echo "The tests do not compile:"; grep -E "^/.*error:|^error:" "$OUT/build" | sort -u | head -20 || tail -20 "$OUT/build"
  exit 1
fi
BUNDLE="$(swift build --show-bin-path)/BitlathePackageTests.xctest"

ALL=(${(f)"$(grep -hoE "^(final )?class [A-Za-z0-9_]+ *: *XCTestCase" -r Tests | sed -E 's/^(final )?class ([A-Za-z0-9_]+).*/\2/' | sort -u | grep -E "$PATTERN" || true)"})
PERF=(${(M)ALL:#Performance*})
UNIT=(${ALL:#Performance*})
[[ ${#ALL} -gt 0 ]] || { echo "No test class matches $PATTERN"; exit 1 }

# One process per class, JOBS at a time, so a slow class never holds up a group.
FAILED=0
run_class() { xcrun xctest -XCTest "BitlatheTests.$1" "$BUNDLE" > "$OUT/$1.log" 2>&1 || touch "$OUT/$1.failed" }
for c in $UNIT; do
  while (( ${#jobstates} >= JOBS )); do sleep 0.05; done
  run_class "$c" &
done
wait
for c in $PERF; do run_class "$c"; done

RAN=0
for c in $ALL; do
  N="$(grep -oE "Executed [0-9]+ test" "$OUT/$c.log" | tail -1 | grep -oE "[0-9]+" || echo 0)"
  RAN=$((RAN + N))
  if [[ -e "$OUT/$c.failed" || "$N" == 0 ]]; then
    FAILED=$((FAILED + 1)); echo "FAILED $c"; grep -E "error:|Fatal|crash" "$OUT/$c.log" | head -20 || tail -5 "$OUT/$c.log"
  fi
done
echo "Ran $RAN tests in ${#ALL} classes; $FAILED classes failed"
(( FAILED == 0 ))
