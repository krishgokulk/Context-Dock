#!/usr/bin/env python3
"""Lists live Rex sessions and custom init.lua actions for the Rex Sessions & Tabs sheet."""

import json
import os
import subprocess
import sys


def main():
    pack_dir = os.environ.get("DORAX_PACK_DIR") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    catalog_py = os.path.join(pack_dir, "commands", "catalog.py")
    query = os.environ.get("DORAX_QUERY", "").strip().lower()
    flt = os.environ.get("DORAX_FILTER", "All").strip()

    proc = subprocess.run([sys.executable, catalog_py], capture_output=True, text=True, timeout=4, check=False)
    data = json.loads(proc.stdout) if proc.stdout.strip() else {"actions": []}

    items = []
    for act in data.get("actions") or []:
        aid = act.get("id", "")
        is_session = aid.startswith("rex.session.")
        is_lua = aid.startswith("rex.lua.")
        if not (is_session or is_lua):
            continue
        if flt == "Sessions" and not is_session:
            continue
        if flt == "Custom Actions" and not is_lua:
            continue
        title = act.get("title", "")
        subtitle = act.get("subtitle", "")
        if query and query not in f"{title} {subtitle} {' '.join(act.get('keywords') or [])}".lower():
            continue
        argv = act.get("run_argv") or []
        items.append({
            "id": aid,
            "title": title,
            "subtitle": subtitle,
            "icon": act.get("icon") or "terminal",
            "tag": "Session" if is_session else (act.get("category") or "init.lua"),
            "tag_color": "#6366F1" if is_session else "#10B981",
            "actions": [
                {
                    "id": "run",
                    "title": "Switch Session" if is_session else "Run Action",
                    "type": "cli",
                    "binary": argv[0] if argv else "rex",
                    "args": argv[1:] if len(argv) > 1 else [],
                    "primary": True,
                }
            ],
        })

    if not items:
        items.append({
            "id": "rex-empty",
            "title": "No Rex sessions or custom actions found",
            "subtitle": "Install the rex CLI or add actions in ~/.config/rex/init.lua",
            "icon": "terminal",
            "tag": "Info",
        })

    print(json.dumps({"items": items}))


if __name__ == "__main__":
    main()
