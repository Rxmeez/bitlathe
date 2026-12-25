#!/bin/zsh
# Many screenshots at once. Usage: scripts/shots.sh <outdir> < specs     (or: scripts/shots.sh <outdir> specs.txt)
# One line per picture:  name | light or dark | what | extra launch arguments
#          steps:<a;;b;;c>     scripted interaction, see App/Harness/DebugSteps.swift (raise WAIT to cover it);
#                              log: lines are printed after the picture's path
#   what:  home                the empty home screen
#          text:<text>         home with this text in the box (\n for a new line)
#          file:<path>         home with this file's text in the box
#          tool:<id>[#sample]  a tool's screen, with one of its samples
# Example:  json | dark | text:{"a":1} |
#           diff | light | tool:text.diff#0 | -BLInspector YES
# Each picture has its own copy of the dev app, stopped by process id afterwards, so nothing else is disturbed.
# A menu or popover that is open is a window of its own, and is saved beside it as <name>+1.png.
# SIZE=1400 (long edge of the saved picture), WAIT=3 (seconds before the capture), JOBS=4.
set -euo pipefail
setopt extended_glob
NL=$'\n'
cd "$(dirname "$0")/.."
OUT="$1"; mkdir -p "$OUT"
APP="$PWD/.build/DerivedData/Build/Products/Debug/Bitlathe Dev.app/Contents/MacOS/Bitlathe Dev"
[[ -x "$APP" ]] || { echo "Build first: BUILD_ONLY=1 scripts/run.sh"; exit 1 }
FINDER="$PWD/.build/window-id"
if [[ ! -x "$FINDER" ]]; then
  swiftc -O -o "$FINDER" - <<'SWIFT'
import CoreGraphics
let pid = Int(CommandLine.arguments[1]) ?? 0
let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
func area(_ w: [String: Any]) -> Double {
    let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (b["Width"] ?? 0) * (b["Height"] ?? 0)
}
if CommandLine.arguments.count > 2 {  // open menus and popovers, which are windows of their own
    for w in all where (w[kCGWindowOwnerPID as String] as? Int) == pid && w[kCGWindowIsOnscreen as String] as? Bool == true && area(w) > 2_000 && area(w) <= 90_000 {
        if let id = w[kCGWindowNumber as String] { print(id) }
    }
    exit(0)
}
let mine = all.filter { ($0[kCGWindowOwnerPID as String] as? Int) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 && area($0) > 90_000 }
if let w = mine.max(by: { area($0) < area($1) }), let id = w[kCGWindowNumber as String] { print(id) }
SWIFT
fi

trim() { print -rn -- "${${1##[[:space:]]#}%%[[:space:]]#}" }

shot() {
  for _ in {1..600}; do mkdir "$FOCUS" 2>/dev/null && break; sleep 0.25; done
  shot "$@"; rmdir "$FOCUS" 2>/dev/null || true
}

shot() {
  local name="$1" look="$2" what="$3" extra="$4" text="" id=""
  local args=(-BLHarness YES -bl.appearance "$look" -ApplePersistenceIgnoreState YES)
  case "$what" in
    home) args+=(-BLTool home) ;;
    text:*) text="${what#text:}"; args+=(-BLTool home -BLHomeText64 "$(printf '%b' "$text" | base64 | tr -d '\n')") ;;
    file:*) args+=(-BLTool home -BLHomeText64 "$(base64 < "${what#file:}" | tr -d '\n')") ;;
    steps:*) args+=(-BLTool home -BLSteps64 "$(print -rn -- "${${what#steps:}//;;/$NL}" | base64 | tr -d '\n')") ;;
    tool:*) text="${what#tool:}"; args+=(-BLTool "${text%%\#*}"); [[ "$text" == *"#"* ]] && args+=(-BLSample "${text##*\#}") ;;
    *) echo "$name: unknown target $what"; return 1 ;;
  esac
  [[ -n "$extra" ]] && args+=(${(Q)${(z)extra}})
  "$APP" "${args[@]}" > "$OUT/$name.log" 2>/dev/null &
  local pid=$!
  sleep "${WAIT:-3}"
  for _ in {1..20}; do id="$("$FINDER" $pid)"; [[ -n "$id" ]] && break; sleep 0.25; done
  if [[ -n "$id" ]] && screencapture -x -o -l "$id" "$OUT/$name.png"; then
    sips -Z "${SIZE:-1400}" "$OUT/$name.png" >/dev/null; echo "$OUT/$name.png"
    local n=1
    for id in $("$FINDER" $pid over); do screencapture -x -o -l "$id" "$OUT/$name+$n.png" && echo "$OUT/$name+$n.png"; ((n++)); done
  else
    echo "$name: no window to capture"
  fi
  kill $pid 2>/dev/null || true
  wait $pid 2>/dev/null || true
  [[ -s "$OUT/$name.log" ]] && sed "s/^/  $name: /" "$OUT/$name.log"; rm -f "$OUT/$name.log"
}

while IFS='|' read -r name look what extra || [[ -n "$name" ]]; do
  name="$(trim "$name")"; look="$(trim "$look")"; what="$(trim "$what")"; extra="$(trim "${extra:-}")"
  [[ -z "$name" || "$name" == \#* ]] && continue
  while (( ${#jobstates} >= ${JOBS:-4} )); do sleep 0.1; done
  shot "$name" "$look" "$what" "$extra" < /dev/null &
done < "${2:-/dev/stdin}"
wait
