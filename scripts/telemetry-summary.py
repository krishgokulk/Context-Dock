#!/usr/bin/env python3
"""telemetry-summary.py — Owner visibility for B8 opt-in crash-free % and per-feature usage.

Reads local opt-in telemetry from:
  ~/Library/Application Support/Context-Dock/crash-usage-telemetry.json
and optionally aggregates `dorax-telemetry-v1` JSON blocks from GitHub issues labeled `telemetry`:

    ./scripts/telemetry-summary.py                  # local Mac crash-free % & per-feature usage
    ./scripts/telemetry-summary.py --file <path>    # inspect a specific telemetry JSON file
    ./scripts/telemetry-summary.py --github         # also aggregate beta reports from GitHub issues
    ./scripts/telemetry-summary.py --json           # emit machine-readable aggregate JSON

Read-only, standard library only.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from collections import Counter
from typing import Any

DEFAULT_TELEMETRY_PATH = os.path.expanduser(
    "~/Library/Application Support/Context-Dock/crash-usage-telemetry.json"
)

FEATURE_TITLES: dict[str, str] = {
    "globalFind": "Find (Global Context)",
    "generalChat": "General Chat",
    "appPet": "App Pet",
    "combinedChat": "Combined Chat",
    "selectionScope": "Act on this (Selection Scope)",
    "clipboardHistory": "Clipboard History",
    "shortcutsAndPacks": "Shortcuts & App Packs",
    "mcpTools": "MCP Tools",
    "mediaDock": "Media Dock",
    "receiptsHistory": "Receipts & History",
    "problemReport": "Feedback & Problem Report",
}

BETA_TARGET = 99.5


def load_local_snapshot(path: str) -> dict[str, Any] | None:
    if not os.path.isfile(path):
        return None
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
        return data if isinstance(data, dict) else None
    except (OSError, json.JSONDecodeError):
        return None


def extract_wire_blocks(markdown: str) -> list[dict[str, Any]]:
    blocks: list[dict[str, Any]] = []
    for match in re.finditer(r"```json\s*(\{.*?\})\s*```", markdown, re.S):
        try:
            obj = json.loads(match.group(1))
        except json.JSONDecodeError:
            continue
        if isinstance(obj, dict) and obj.get("schema") == "dorax-telemetry-v1":
            blocks.append(obj)
    return blocks


def fetch_github_reports() -> list[dict[str, Any]]:
    if not shutil.which("gh"):
        return []
    try:
        proc = subprocess.run(
            [
                "gh",
                "issue",
                "list",
                "--label",
                "telemetry",
                "--state",
                "all",
                "--limit",
                "200",
                "--json",
                "number,title,body",
            ],
            capture_output=True,
            text=True,
            timeout=30,
        )
        if proc.returncode != 0 or not proc.stdout.strip():
            return []
        issues = json.loads(proc.stdout)
    except (OSError, subprocess.TimeoutExpired, json.JSONDecodeError):
        return []

    reports: list[dict[str, Any]] = []
    for issue in issues if isinstance(issues, list) else []:
        body = issue.get("body") or ""
        reports.extend(extract_wire_blocks(body))
    return reports


def normalize_local_to_wire(snap: dict[str, Any]) -> dict[str, Any]:
    total = max(0, int(snap.get("totalSessions", 0) or 0))
    crashed = max(0, min(total, int(snap.get("crashedSessions", 0) or 0)))
    raw_counts = snap.get("featureCounts") or {}
    features = [
        {"id": key, "count": max(0, int(val))}
        for key, val in raw_counts.items()
        if isinstance(val, (int, float)) and int(val) > 0
    ]
    crashes = []
    for rec in snap.get("recentCrashes") or []:
        if not isinstance(rec, dict):
            continue
        frames = rec.get("topFrames") or []
        crashes.append(
            {
                "appVersion": str(rec.get("appVersion", "unknown")),
                "signalOrException": str(rec.get("signalOrException", "Crash")),
                "terminationReason": str(rec.get("terminationReason", "")),
                "topFrame": str(frames[0]) if frames else None,
            }
        )
    return {
        "schema": "dorax-telemetry-v1",
        "totalSessions": total,
        "crashedSessions": crashed,
        "features": features,
        "recentCrashes": crashes,
    }


def aggregate(records: list[dict[str, Any]]) -> dict[str, Any]:
    total_sessions = 0
    crashed_sessions = 0
    feature_counter: Counter[str] = Counter()
    crash_signatures: Counter[str] = Counter()

    for rec in records:
        t = max(0, int(rec.get("totalSessions", 0) or 0))
        c = max(0, min(t, int(rec.get("crashedSessions", 0) or 0)))
        total_sessions += t
        crashed_sessions += c
        for feat in rec.get("features") or []:
            if isinstance(feat, dict) and feat.get("id") in FEATURE_TITLES:
                count = max(0, int(feat.get("count", 0) or 0))
                if count > 0:
                    feature_counter[feat["id"]] += count
        for crash in rec.get("recentCrashes") or []:
            if isinstance(crash, dict):
                sig = f"{crash.get('appVersion', 'unknown')} · {crash.get('signalOrException', 'Crash')}"
                if crash.get("topFrame"):
                    sig += f" ({crash['topFrame']})"
                crash_signatures[sig] += 1

    crash_free_sessions = max(0, total_sessions - crashed_sessions)
    crash_free_pct = (
        round((crash_free_sessions / total_sessions) * 100.0, 1)
        if total_sessions > 0
        else None
    )
    total_uses = sum(feature_counter.values())
    ranked = sorted(
        FEATURE_TITLES.keys(),
        key=lambda k: (-feature_counter[k], FEATURE_TITLES[k]),
    )
    return {
        "reportCount": len(records),
        "totalSessions": total_sessions,
        "crashFreeSessions": crash_free_sessions,
        "crashedSessions": crashed_sessions,
        "crashFreePercentage": crash_free_pct,
        "meetsBetaTarget": (crash_free_pct >= BETA_TARGET) if crash_free_pct is not None else None,
        "totalFeatureUses": total_uses,
        "features": [
            {
                "id": key,
                "title": FEATURE_TITLES[key],
                "count": feature_counter[key],
                "sharePercentage": round((feature_counter[key] / total_uses) * 100.0, 1)
                if total_uses > 0
                else 0.0,
            }
            for key in ranked
        ],
        "topCrashSignatures": [
            {"signature": sig, "count": cnt}
            for sig, cnt in crash_signatures.most_common(10)
        ],
    }


def render_markdown(summary: dict[str, Any], source_label: str) -> str:
    pct = summary["crashFreePercentage"]
    pct_str = f"{pct:.1f}%" if pct is not None else "—"
    gate = (
        "meets ≥ 99.5% target"
        if summary["meetsBetaTarget"] is True
        else ("below 99.5% target" if summary["meetsBetaTarget"] is False else "no sessions recorded")
    )
    lines = [
        f"# DoraX Crash & Anonymous Usage Summary ({source_label})",
        "",
        f"- **Crash-free sessions:** **{pct_str}** "
        f"({summary['crashFreeSessions']} of {summary['totalSessions']} sessions, "
        f"{summary['crashedSessions']} crashed — {gate})",
        f"- **Total anonymous feature uses:** {summary['totalFeatureUses']}",
        f"- **Sources aggregated:** {summary['reportCount']}",
        "",
        "## Per-Feature Usage",
        "",
        "| Feature | Count | Share |",
        "|---|---:|---:|",
    ]
    for row in summary["features"]:
        lines.append(f"| {row['title']} | {row['count']} | {row['sharePercentage']:.1f}% |")

    lines.extend(["", "## Crash Signatures", ""])
    if not summary["topCrashSignatures"]:
        lines.append("No crashes recorded.")
    else:
        for item in summary["topCrashSignatures"]:
            lines.append(f"- ({item['count']}×) `{item['signature']}`")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser(description="Summarize DoraX opt-in crash-free % and feature usage.")
    parser.add_argument("--file", default=DEFAULT_TELEMETRY_PATH, help="Local telemetry JSON path")
    parser.add_argument("--github", action="store_true", help="Also aggregate GitHub 'telemetry' issues")
    parser.add_argument("--no-local", action="store_true", help="Skip local Mac telemetry file")
    parser.add_argument("--json", action="store_true", help="Output aggregate JSON")
    args = parser.parse_args()

    records: list[dict[str, Any]] = []
    sources: list[str] = []

    if not args.no_local:
        local = load_local_snapshot(args.file)
        if local is not None:
            records.append(normalize_local_to_wire(local))
            sources.append("local Mac")

    if args.github:
        gh_records = fetch_github_reports()
        records.extend(gh_records)
        sources.append(f"GitHub ({len(gh_records)} issue report(s))")

    summary = aggregate(records)
    if args.json:
        print(json.dumps(summary, indent=2, sort_keys=True))
    else:
        label = " + ".join(sources) if sources else "no opt-in telemetry recorded yet"
        print(render_markdown(summary, label))
    return 0


if __name__ == "__main__":
    sys.exit(main())
