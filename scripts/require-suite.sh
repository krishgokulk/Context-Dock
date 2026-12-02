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
# Reads the result bundle, not the console log: the log's line format differs between Xcode
# versions (CI prints "✔ Test fn() passed" with no suite name), the bundle's tree does not.
#
#   scripts/require-suite.sh TurnDriverReplayTests 10

SUITE="${1:?suite name}"
MIN="${2:-1}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MAIN_DIR="$(git -C "$ROOT_DIR" worktree list --porcelain 2>/dev/null | awk 'NR==1{print $2}')"
RESULTS="${MAIN_DIR:-$ROOT_DIR}/.build/XcodeTestDerivedData/Logs/Test"

BUNDLE="$(ls -td "$RESULTS"/*.xcresult 2>/dev/null | head -1 || true)"
[ -n "$BUNDLE" ] || { echo "error: no result bundle in $RESULTS" >&2; exit 1; }

xcrun xcresulttool get test-results tests --path "$BUNDLE" | python3 -I -c '
import json, sys
suite, minimum = sys.argv[1], int(sys.argv[2])
passed = failed = 0
def walk(node):
    global passed, failed
    if node.get("nodeType") == "Test Suite" and node.get("name") == suite:
        for case in node.get("children", []):
            if case.get("nodeType") != "Test Case":
                continue
            # A withKnownIssue test reports "Expected Failure": it ran and behaved as declared.
            if case.get("result") in ("Passed", "Expected Failure"):
                passed += 1
            else:
                failed += 1
        return
    for child in node.get("children", []):
        walk(child)
for root in json.load(sys.stdin).get("testNodes", []):
    walk(root)
print(f"{suite}: {passed} passed, {failed} failed (need >= {minimum} passed)")
sys.exit(0 if failed == 0 and passed >= minimum else 1)
' "$SUITE" "$MIN"
