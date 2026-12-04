#!/usr/bin/env bash
# Live baseline checks. Never submits messages, executes results, or clears threads.
# Usage: hand-check.sh [--no-build] [--scope BUNDLE_ID] [--query TEXT] [--screenshots DIR]
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export HAND_CHECK_ROOT="$ROOT_DIR"
exec python3 - "$@" <<'PY'
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

parser = argparse.ArgumentParser(description="Check Global and General Chat without sending messages or opening other apps.")
parser.add_argument('--no-build', action='store_true')
parser.add_argument('--scope', help='Optional already-running, nonprivate app bundle ID; never launches it')
parser.add_argument('--query', help='Optional text to type, without executing it')
parser.add_argument('--screenshots', type=Path)
args = parser.parse_args()
root = Path(os.environ['HAND_CHECK_ROOT'])
shots = args.screenshots or Path(tempfile.mkdtemp(prefix='dorax-hand-check-'))
shots.mkdir(parents=True, exist_ok=True)
if args.scope:
    # Read running apps only. Treat the bundle ID as data, never AppleScript source.
    result = subprocess.run(['osascript', '-l', 'JavaScript', '-e', '''
ObjC.import('AppKit');
JSON.stringify(ObjC.deepUnwrap($.NSWorkspace.sharedWorkspace.runningApplications).map(a => ObjC.unwrap(a.bundleIdentifier)).filter(Boolean));
'''], capture_output=True, text=True, check=True)
    if args.scope.lower() not in [s.lower() for s in json.loads(result.stdout)]:
        parser.error('--scope must identify an already-running app')
if not args.no_build:
    subprocess.run([str(root / 'scripts/dev-run.sh')], check=True)

def command(*parts):
    result = subprocess.run([str(root / 'scripts/corner.sh'), *parts], capture_output=True, text=True, check=True)
    state = json.loads(result.stdout)
    expected = parts[0] + (':' + parts[1] if len(parts) > 1 else '')
    if state.get('after') != expected:
        raise RuntimeError('Received another command’s state; stop concurrent hand checks')
    return state

def capture(name):
    # Capture only the Corner, never the desktop or a larger owner window.
    try:
        result = subprocess.run(['swift', '-e', '''
import CoreGraphics
let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
let matches = windows.filter {
    $0[kCGWindowOwnerName as String] as? String == "Context-Dock"
    && $0[kCGWindowName as String] as? String == "ContextDock"
}
if matches.count == 1, let id = matches[0][kCGWindowNumber as String] as? Int { print(id) }
'''], check=True, capture_output=True, text=True)
        window_id = result.stdout.strip()
        if not window_id.isdecimal():
            return None
        output = shots / name
        subprocess.run(['screencapture', '-x', '-o', '-l', window_id, str(output)], check=True, capture_output=True)
        return str(output) if output.exists() and output.stat().st_size else None
    except (OSError, subprocess.SubprocessError):
        return None

rows = []
failures = 0
def check(label, state, condition, screenshot=None):
    global failures
    path = capture(screenshot) if screenshot else None
    ok = bool(condition)
    failures += not ok
    # JSON state is evidence of behavior; screenshots require a separate by-eye review.
    rows.append((label, 'PASS' if ok else 'FAIL', json.dumps(state, ensure_ascii=False), path or ('unavailable — visual review required' if screenshot else '—')))

try:
    for placement in ('centre', 'bottom'):
        command(placement)
        state = command('global')
        check(f'{placement}: Global Context', state,
              state.get('mode') == 'globalContext' and state.get('onScreen') is True
              and state.get('centred') is (placement == 'centre'), f'{placement}-global.png')
        if args.query is not None:
            state = command('type', args.query)
            check(f'{placement}: typed query', state, state.get('query') == args.query, f'{placement}-query.png')
            command('type', '')
        state = command('general')
        check(f'{placement}: General Chat', state,
              state.get('mode') == 'general' and state.get('onScreen') is True, f'{placement}-general.png')
    if args.scope:
        command('global')
        command('scope', args.scope)
        state = command('card', 'open')
        check('Explicit app Settings card', state,
              state.get('appBundleID', '').lower() == args.scope.lower() and state.get('scopeCardOpen') is True,
              'app-card.png')
        command('card', 'close')
except Exception as error:
    failures += 1
    rows.append(('Runner error', 'FAIL', str(error), '—'))
finally:
    try:
        command('hide')
    except Exception as error:
        failures += 1
        rows.append(('Hide overlay', 'FAIL', str(error), '—'))

report = ['### Agent-run baseline checks', '', '| Step | State result | Observed | Screenshot |', '|---|---|---|---|']
for row in rows:
    report.append('| ' + ' | '.join(str(value).replace('|', '&#124;').replace('\n', ' ') for value in row) + ' |')
report += ['', 'State checks do not replace visual review or feature-specific checks. No messages were sent and no threads were cleared.']
text = '\n'.join(report) + '\n'
(shots / 'report.md').write_text(text)
print(text)
print(f'Report: {shots / "report.md"}')
sys.exit(1 if failures else 0)
PY
