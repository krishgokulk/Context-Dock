#!/usr/bin/env python3
"""janitor.py — Zero-touch deterministic housekeeping for Context-Dock.

Safe, reversible, non-destructive cleanup designed for scheduled unattended runs:
1. Prunes merged worktrees, PR test worktrees, and redundant non-main `.build` folders
   via `scripts/clean-worktrees.sh --merged --pr --prune-builds` (never touches dirty or unmerged worktrees).
2. Removes zero-byte macOS/Google Drive `Icon\\r` markers (which break codesign under PBXFileSystemSynchronizedRootGroup).
3. Removes untracked Google Drive / Finder `* (1).*` conflict copies ONLY when:
   - The file is untracked in git (`??`), AND
   - Its base file exists, AND
   - Its exact SHA-1 blob already exists in git history (`git cat-file -e <blob>`) OR matches the base file byte-for-byte.
   (Any `* (1).*` file containing unique unrecorded work is NEVER deleted and is reported instead.)
4. Verifies `.claude/skills` <-> `.agents/skills` parity via `scripts/check-skills-parity.sh`.
5. Updates `graphify-out/graph.json` (AST-only, zero API cost) when behind HEAD.
"""
import filecmp
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DRY_RUN = "--dry-run" in sys.argv


def run(cmd, cwd=ROOT, timeout=300):
    return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout)


def clean_icon_markers():
    removed = 0
    skip_dirs = {".git", ".build", "build", "DerivedData", "node_modules", "context-Dock-app"}
    roots = [ROOT]
    git_refs = os.path.join(ROOT, ".git", "refs")
    if os.path.isdir(git_refs):
        roots.append(git_refs)
    for scan_root in roots:
        for dirpath, dirnames, filenames in os.walk(scan_root):
            if scan_root == ROOT:
                dirnames[:] = [d for d in dirnames if d not in skip_dirs]
            for fn in filenames:
                if fn == "Icon\r":
                    full = os.path.join(dirpath, fn)
                    try:
                        if os.path.getsize(full) == 0:
                            if not DRY_RUN:
                                os.remove(full)
                            removed += 1
                    except OSError:
                        pass
    return removed


def clean_verified_sync_duplicates():
    res = run(["git", "status", "--porcelain", "-uall"])
    if res.returncode != 0:
        return [], ["git status failed"]

    removed = []
    kept_unique = []
    dup_re = re.compile(r"^(.*) \([0-9]+\)(\.[^/]+)?$")

    for line in res.stdout.splitlines():
        if not line.startswith("?? "):
            continue
        rel = line[3:]
        if rel.startswith('"') and rel.endswith('"'):
            # decode git C-escaped path safely
            rel = bytes(rel[1:-1], "utf-8").decode("unicode_escape").encode("latin1").decode("utf-8")
        if rel.startswith("context-Dock-app/"):
            continue

        m = dup_re.match(rel)
        if not m:
            continue
        base_rel = (m.group(1) + (m.group(2) or ""))
        full_dup = os.path.join(ROOT, rel)
        full_base = os.path.join(ROOT, base_rel)
        if not os.path.isfile(full_dup) or not os.path.isfile(full_base):
            continue

        same_as_current = filecmp.cmp(full_dup, full_base, shallow=False)
        in_git_history = False
        if not same_as_current:
            h = run(["git", "hash-object", full_dup])
            blob = h.stdout.strip()
            if h.returncode == 0 and blob:
                in_git_history = run(["git", "cat-file", "-e", blob]).returncode == 0

        if same_as_current or in_git_history:
            if not DRY_RUN:
                os.remove(full_dup)
            removed.append(rel)
        else:
            kept_unique.append(rel)

    return removed, kept_unique


def prune_worktrees():
    if DRY_RUN:
        res = run([os.path.join(ROOT, "scripts/clean-worktrees.sh")])
    else:
        res = run([os.path.join(ROOT, "scripts/clean-worktrees.sh"), "--merged", "--pr", "--prune-builds"])
    pruned_lines = [
        l.strip() for l in res.stdout.splitlines()
        if ("removed" in l or "pruned" in l)
    ]
    return pruned_lines


def check_skills_parity():
    res = run([os.path.join(ROOT, "scripts/check-skills-parity.sh")])
    return res.returncode == 0, (res.stdout + res.stderr).strip()


def refresh_graphify():
    graph_json = os.path.join(ROOT, "graphify-out/graph.json")
    graphify_bin = shutil.which("graphify") or os.path.expanduser("~/.local/bin/graphify")
    if not os.path.isfile(graphify_bin):
        return "graphify binary not found (skipped)"

    need_update = not os.path.exists(graph_json)
    if not need_update:
        mtime = int(os.path.getmtime(graph_json))
        behind = run(["git", "rev-list", "--count", f"--since=@{mtime}", "HEAD"]).stdout.strip()
        need_update = behind not in ("", "0")

    if not need_update:
        return "up-to-date (0 commits behind)"
    if DRY_RUN:
        return "would run graphify update"

    res = run([graphify_bin, "update", ROOT], timeout=180)
    return "refreshed" if res.returncode == 0 else f"update failed (exit {res.returncode})"


def main():
    icons = clean_icon_markers()
    dups_removed, dups_kept = clean_verified_sync_duplicates()
    wt_actions = prune_worktrees()
    parity_ok, parity_msg = check_skills_parity()
    graph_status = refresh_graphify()

    print(f"Janitor summary ({'DRY RUN' if DRY_RUN else 'LIVE'}):")
    print(f"- Worktrees / .build pruned: {len(wt_actions)}" + (f" ({'; '.join(wt_actions[:5])})" if wt_actions else " (already clean)"))
    print(f"- Sync artifacts removed: {icons} Icon\\r marker(s), {len(dups_removed)} verified `(1)` duplicate(s)")
    print(f"- Skills parity: {'OK' if parity_ok else 'DIVERGED — ' + parity_msg}")
    print(f"- Knowledge graph: {graph_status}")
    if dups_kept:
        print(f"- Needs review (untracked `(1)` files NOT in git history, left untouched): {', '.join(dups_kept)}")

    sys.exit(0 if parity_ok else 1)


if __name__ == "__main__":
    main()
