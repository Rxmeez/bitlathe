#!/bin/zsh
# How well does the on-device model pick tools? Runs scripts/advisor-corpus.txt through the app's own shortlist, helper
# and checks, against the real model on this Mac. Needs Apple Intelligence; takes about two minutes (the model answers
# one question at a time, so splitting the work over processes does not make it faster).
#   scripts/eval-advisor.sh            everything, with the failures listed
#   scripts/eval-advisor.sh tune       one set (tune, quiet, held, blind, quietblind, fresh, freshquiet or what)
#   QUIET=1 scripts/eval-advisor.sh held   only the scores, to keep the held-out set unseen
#   ALL=1 scripts/eval-advisor.sh      ask the model about every line, also those the rules answer first in the app
#   DRY=1 scripts/eval-advisor.sh      only the shortlist; no model, a few seconds
#   scripts/eval-advisor.sh whole:tune  rules and model together, as the screen shows it (MODEL=0: the rules alone)
#   scripts/eval-advisor.sh show:lines.txt  what the screen says for each line of a file, without the model
# ADVISOR=path uses that helper instead of building one from Sources/BitlatheAdvisor.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh
SET="${1:-}"
acquire_build_slot
if [[ -z "${ADVISOR:-}" && "${DRY:-0}" != 1 ]]; then
  # Like embed-cli.sh: Xcode's SDK may lack the model's framework while the Command Line Tools have it.
  CLT=/Library/Developer/CommandLineTools
  [[ -d "$(xcrun --sdk macosx --show-sdk-path)/System/Library/Frameworks/FoundationModels.framework" ]] || export DEVELOPER_DIR="$CLT"
  swift build -c release --product bl-advisor --scratch-path .build/eval-advisor 2>&1 | grep -E "error:" || true
  ADVISOR="$(swift build -c release --product bl-advisor --scratch-path .build/eval-advisor --show-bin-path)/bl-advisor"
  unset DEVELOPER_DIR
  "$ADVISOR" --status || die "the on-device model cannot be used on this Mac"
fi
swift build --build-tests 2>&1 | grep -E "error:|Build complete" || true
BUNDLE="$(swift build --show-bin-path)/BitlathePackageTests.xctest"
release_build_slot
TEST=AdvisorEvalTests/testAdvisorEval
if [[ "$SET" == whole:* ]]; then TEST=AdvisorEvalTests/testWholeSystem; SET="${SET#whole:}"; export BL_WHOLE_EVAL="$ADVISOR" BL_WHOLE_MODEL="${MODEL:-1}"; fi
if [[ "$SET" == show:* ]]; then TEST=AdvisorEvalTests/testShow; export BL_SHOW="${SET#show:}"; fi
BL_ADVISOR_EVAL="${ADVISOR:-/nonexistent}" BL_ADVISOR_CORPUS="$PWD/scripts/advisor-corpus.txt" BL_ADVISOR_SET="$SET" BL_ADVISOR_QUIET="${QUIET:-0}" BL_ADVISOR_DRY="${DRY:-0}" BL_ADVISOR_ALL="${ALL:-0}" \
  xcrun xctest -XCTest "BitlatheTests.$TEST" "$BUNDLE" 2>&1 | grep -E "^EVAL|error:" | sed 's/^EVAL //'
