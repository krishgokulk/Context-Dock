#!/usr/bin/env bash
set -euo pipefail

# Fails unless the named swift-testing suite actually ran in the last test run, with at least
# MIN tests passing and none failing.
#
# scripts/test.sh can report a stale pass (it reads the newest result, and a truncated run
# still prints a count), so "CI is green" says nothing about whether a given suite ran. The
# replay turn driver (#508) guards fixed routing bugs; a run where it silently did not run
# must not count as a pass.
#
#   scripts/require-suite.sh TurnDriverReplayTests 10

SUITE="${1:?suite name}"
MIN="${2:-1}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MAIN_DIR="$(git -C "$ROOT_DIR" worktree list --porcelain 2>/dev/null | awk 'NR==1{print $2}')"
LOG="${MAIN_DIR:-$ROOT_DIR}/.build/XcodeTestDerivedData/last-test-run.log"

[ -f "$LOG" ] || { echo "error: no test log at $LOG" >&2; exit 1; }
# A withKnownIssue test reports "recorded an expected failure": it ran and behaved as declared.
passed=$(grep -cE "^Test case '$SUITE/.*' (passed|recorded an expected failure)" "$LOG" || true)
failed=$(grep -c "^Test case '$SUITE/.*' failed" "$LOG" || true)
echo "$SUITE: $passed passed, $failed failed (need >= $MIN passed)"
[ "$failed" -eq 0 ] && [ "$passed" -ge "$MIN" ]
