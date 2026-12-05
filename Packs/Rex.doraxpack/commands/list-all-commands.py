#!/usr/bin/env python3
"""Lists all 230+ Rex Command Palette & init.lua actions in the Rex All Commands sheet."""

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
        category = act.get("category") or "App"
        is_lua = aid.startswith("rex.lua.")
        if flt == "Custom" and not is_lua:
            continue
        if flt not in ("", "All", "Custom") and category.lower() != flt.lower():
            continue
        title = act.get("title", "")
        subtitle = act.get("subtitle", "")
        hay = f"{title} {subtitle} {category} {' '.join(act.get('keywords') or [])}".lower()
        if query and not all(w in hay for w in query.split()):
            continue
        argv = act.get("run_argv") or []
        enabled = act.get("enabled", True)
        disabled_reason = act.get("disabled_reason")
        items.append({
            "id": aid,
            "title": title,
            "subtitle": disabled_reason if (not enabled and disabled_reason) else subtitle,
            "icon": act.get("icon") or "terminal",
            "tag": "Unavailable" if not enabled else ("init.lua" if is_lua else category),
            "tag_color": "#94A3B8" if not enabled else ("#10B981" if is_lua else "#6366F1"),
            "actions": [
                {
                    "id": "run",
                    "title": "Run Command",
                    "type": "cli",
                    "binary": argv[0] if argv else "rex",
                    "args": argv[1:] if len(argv) > 1 else [],
                    "primary": True,
                }
            ] if enabled and argv else [],
        })

    print(json.dumps({"items": items[:150]}))


if __name__ == "__main__":
    main()
