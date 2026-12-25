#!/bin/zsh
# Pictures in quick succession, to judge movement by. Usage: scripts/frames.sh <outdir> < specs
# A spec is a line as for scripts/shots.sh (only `steps:` targets):   name | light or dark | steps:<a;;b;;c> | extra arguments
# The window is recorded at 60 frames a second. Every `mark:<name>` step starts a cut: the frames that differ from the one
# before, for SPAN milliseconds (400), saved as <name>-<mark>-<ms>.png, and printed.
# The pictures are SIZE (1280x820): give the window that size in the first step.
# One at a time: the system records one window reliably, and not two that start together.
# Example:  type | light | steps:wait:500;;mark:key;;type:g;;wait:600;;mark:esc;;key:esc;;wait:600 |
set -euo pipefail
setopt extended_glob
NL=$'\n'
cd "$(dirname "$0")/.."
OUT="$1"; mkdir -p "$OUT"
APP="$PWD/.build/DerivedData/Build/Products/Debug/Bitlathe Dev.app/Contents/MacOS/Bitlathe Dev"
[[ -x "$APP" ]] || { echo "Build first: BUILD_ONLY=1 scripts/run.sh"; exit 1 }
TOOL="$PWD/.build/window-frames"
[[ -x "$TOOL" && "$TOOL" -nt scripts/frames.swift ]] || swiftc -O -swift-version 5 -o "$TOOL" scripts/frames.swift
trim() { print -rn -- "${${1##[[:space:]]#}%%[[:space:]]#}" }

record() {
  local name="$1" look="$2" steps="${3#steps:}" extra="$4"
  local args=(-BLHarness YES -bl.appearance "$look" -ApplePersistenceIgnoreState YES -BLTool home -BLSteps64 "$(print -rn -- "${steps//;;/$NL}${NL}mark:end" | base64 | tr -d '\n')")
  [[ -n "$extra" ]] && args+=(${(Q)${(z)extra}})
  "$APP" "${args[@]}" > "$OUT/$name.log" 2>/dev/null &
  local pid=$!
  "$TOOL" $pid "$OUT/$name.log" "$OUT/$name" "${SPAN:-400}" || true
  kill $pid 2>/dev/null || true
  wait $pid 2>/dev/null || true
  grep -v '^mark ' "$OUT/$name.log" | sed "s/^/  $name: /" || true
  rm -f "$OUT/$name.log"
}

while IFS='|' read -r name look what extra || [[ -n "$name" ]]; do
  name="$(trim "$name")"
  [[ -z "$name" || "$name" == \#* ]] && continue
  while (( ${#jobstates} >= ${JOBS:-1} )); do sleep 0.1; done
  record "$name" "$(trim "$look")" "$(trim "$what")" "$(trim "${extra:-}")" < /dev/null &
done
wait
