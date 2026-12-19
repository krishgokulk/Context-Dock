#!/usr/bin/env python3
"""
Dynamic Action Catalog for Packs/Rex.doraxpack.

Discovers live Rex:
  1. Custom `init.lua` actions (`rex actions --json`, kind == "lua") -> visibility: "global"
  2. Live sessions (`rex ls --json`)                                -> visibility: "global"
  3. Connected Rex client palette actions (`rex -C <cid> actions --json`)
     -> high-signal global / contextual / palette_only tiers, with menu shadow paths
        and live availability checks.

Supports `DORAX_REX_FIXTURE_DIR` for deterministic offline unit tests.
"""

from concurrent.futures import ThreadPoolExecutor
import json
import os
import shutil
import subprocess
import sys

GLOBAL_CLIENT_ACTIONS = {
    "session.new",
    "client.quick_terminal.toggle",
    "client.visibility.toggle",
}

PALETTE_ONLY_CATEGORIES = {"Settings", "Keys"}

PALETTE_ONLY_PREFIXES = (
    "client.update.",
    "client.debug.",
    "client.version.",
    "client.onboarding",
    "client.diagnostics",
    "client.pair_device",
)

# Maps Rex client action IDs to the macOS menu bar paths they upgrade/replace.
SHADOW_MENU_MAP = {
    "session.new": ["File > New Session", "Session > New Session"],
    "client.tab.new": ["File > New Tab", "Tab > New Tab"],
    "client.window.new": ["File > New Window", "Window > New Window"],
    "client.window.close": ["File > Close Window", "Window > Close Window"],
    "client.close": ["File > Close", "Shell > Close"],
    "client.tab.close": ["File > Close Tab", "Tab > Close Tab"],
    "client.tab.next": ["Window > Show Next Tab", "Tab > Show Next Tab"],
    "client.tab.previous": ["Window > Show Previous Tab", "Tab > Show Previous Tab"],
    "client.window.fullscreen.toggle": ["View > Enter Full Screen", "View > Toggle Full Screen"],
    "client.sidebar.toggle": ["View > Toggle Sidebar", "View > Show Sidebar", "View > Hide Sidebar"],
    "client.font.increase": ["View > Bigger", "View > Increase Font Size"],
    "client.font.decrease": ["View > Smaller", "View > Decrease Font Size"],
    "client.font.reset": ["View > Reset Font Size", "View > Actual Size"],
    "client.find.open": ["Edit > Find > Find", "Edit > Find"],
    "client.settings": ["Rex > Settings", "Rex > Preferences"],
    "client.palette.toggle": ["View > Command Palette", "Tools > Command Palette"],
    "pane.split.right": ["Pane > Split Pane Right", "Shell > Split Right"],
    "pane.split.down": ["Pane > Split Pane Down", "Shell > Split Down"],
    "pane.split.left": ["Pane > Split Pane Left"],
    "pane.split.up": ["Pane > Split Pane Up"],
}

CATEGORY_ICONS = {
    "Agents": "sparkles",
    "Session": "rectangle.stack.fill",
    "Tab": "macwindow.badge.plus",
    "Pane": "rectangle.split.2x1",
    "Window": "macwindow",
    "View": "sidebar.left",
    "Find": "magnifyingglass",
    "Host": "server.rack",
    "Settings": "gearshape",
    "Keys": "keyboard",
    "App": "terminal.fill",
}


def find_rex_binary():
    home = os.path.expanduser("~")
    candidates = [
        os.path.join(home, ".local", "bin", "rex"),
        "/opt/homebrew/bin/rex",
        "/usr/local/bin/rex",
        "/Applications/Rex.app/Contents/MacOS/rex",
    ]
    for path in candidates:
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return path
    found = shutil.which("rex")
    return found


def run_json(rex_bin, args, timeout=2.5):
    try:
        proc = subprocess.run(
            [rex_bin] + args,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
        if proc.returncode != 0 or not proc.stdout.strip():
            return False, None
        return True, json.loads(proc.stdout)
    except Exception:
        return False, None


def load_fixture_json(fixture_dir, filename):
    path = os.path.join(fixture_dir, filename)
    if not os.path.isfile(path):
        return None
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return None


def parse_args_schema(schema):
    if not isinstance(schema, dict):
        return []
    props = schema.get("properties")
    if not isinstance(props, dict) or not props:
        return []
    required_set = set(schema.get("required") or [])
    parsed = []
    for key, spec in props.items():
        if not isinstance(spec, dict):
            continue
        raw_type = spec.get("type", "string")
        if isinstance(raw_type, list):
            raw_type = next((t for t in raw_type if t != "null"), "string")
        options = spec.get("enum") if isinstance(spec.get("enum"), list) else None
        arg_type = "select" if options else str(raw_type)
        parsed.append({
            "id": key,
            "title": key.replace("_", " ").title(),
            "type": arg_type,
            "required": key in required_set,
            "description": spec.get("description"),
            "default": str(spec["default"]) if "default" in spec and spec["default"] is not None else None,
            "options": [str(o) for o in options] if options else None,
        })
    return parsed


def split_keywords(raw, extra):
    tokens = []
    if isinstance(raw, str):
        tokens.extend(w.strip() for w in raw.split() if w.strip())
    elif isinstance(raw, list):
        tokens.extend(str(w).strip() for w in raw if str(w).strip())
    for item in extra:
        if item:
            tokens.append(str(item).strip())
    seen = set()
    out = []
    for tok in tokens:
        low = tok.lower()
        if low and low not in seen:
            seen.add(low)
            out.append(tok)
    return out


def pick_icon(category, title, action_name):
    low = f"{title} {action_name}".lower()
    if "antigravity" in low or "agent" in low:
        return "sparkles"
    if "split" in low:
        return "rectangle.split.2x1"
    if "tab" in low:
        return "macwindow.badge.plus"
    if "session" in low:
        return "rectangle.stack.fill"
    if "sidebar" in low:
        return "sidebar.left"
    if "font" in low:
        return "textformat.size"
    if "find" in low:
        return "magnifyingglass"
    if "host" in low or "port" in low:
        return "server.rack"
    if "quick_terminal" in low:
        return "apple.terminal"
    return CATEGORY_ICONS.get(category or "", "terminal")


def build_catalog(rex_bin, server_actions_data, clients_data, sessions_data, client_actions_data, app_client_id):
    out = []
    sessions = (sessions_data or {}).get("sessions") or []
    session_count = len(sessions)
    default_sid = (sessions[0].get("session_id") or "").strip() if sessions else ""

    # 1. User custom `init.lua` actions -> ALWAYS global, headless via Rex server!
    for act in (server_actions_data or {}).get("actions") or []:
        if act.get("kind") != "lua":
            continue
        name = act.get("name", "").strip()
        if not name:
            continue
        title = act.get("title") or name.replace("_", " ").title()
        category = act.get("category") or "Custom"
        source = act.get("source") or "init.lua"
        args = parse_args_schema(act.get("args"))
        out.append({
            "id": f"rex.lua.{name}",
            "title": title,
            "subtitle": f"Rex · {category} ({source})",
            "category": category,
            "keywords": split_keywords(act.get("keywords"), ["rex", name, category, "lua"]),
            "icon": pick_icon(category, title, name),
            "visibility": "global",
            "enabled": True,
            "needs_launch": False,
            "shadows_menu_paths": [],
            "args": args,
            "run_argv": ([rex_bin, "do", "-s", default_sid, name] if default_sid else [rex_bin, "do", name]),
            "safety": "write",
        })

    # 2. Live Rex Sessions -> global quick switchers
    for sess in sessions:
        sid = sess.get("session_id", "").strip()
        label = (sess.get("label") or sid).strip()
        if not sid:
            continue
        run_argv = (
            [rex_bin, "-C", app_client_id, "do", "session.select", f"session_id={sid}"]
            if app_client_id
            else [rex_bin, "do", "session.select", f"session_id={sid}"]
        )
        out.append({
            "id": f"rex.session.{sid}",
            "title": f"Switch to Session: {label}",
            "subtitle": "Rex Session · Live",
            "category": "Session",
            "keywords": split_keywords(None, ["rex", "session", "switch", "go to session", label]),
            "icon": "rectangle.stack.fill",
            "visibility": "global",
            "enabled": True,
            "needs_launch": app_client_id is None,
            "shadows_menu_paths": [],
            "args": [],
            "run_argv": run_argv,
            "safety": "read",
        })

    # 3. Connected Rex App Client Command Palette Actions (230+ actions)
    for act in (client_actions_data or {}).get("actions") or []:
        name = act.get("name", "").strip()
        title = (act.get("title") or "").strip()
        if not name or not title:
            continue
        category = act.get("category") or "App"
        args = parse_args_schema(act.get("args"))

        if name in GLOBAL_CLIENT_ACTIONS:
            visibility = "global"
        elif category in PALETTE_ONLY_CATEGORIES or name.startswith(PALETTE_ONLY_PREFIXES):
            visibility = "palette_only"
        else:
            visibility = "contextual"

        enabled = True
        disabled_reason = None
        if session_count <= 1 and name in {"session.next", "session.previous", "session.collapse_others"}:
            enabled = False
            disabled_reason = "Only 1 session open"

        run_argv = (
            [rex_bin, "-C", app_client_id, "do", name]
            if app_client_id
            else [rex_bin, "do", name]
        )

        out.append({
            "id": f"rex.client.{name}",
            "title": title,
            "subtitle": f"Rex · {category}",
            "category": category,
            "keywords": split_keywords(act.get("keywords"), ["rex", category, name]),
            "icon": pick_icon(category, title, name),
            "visibility": visibility,
            "enabled": enabled,
            "disabled_reason": disabled_reason,
            "needs_launch": app_client_id is None,
            "shadows_menu_paths": SHADOW_MENU_MAP.get(name, []),
            "args": args,
            "run_argv": run_argv,
            "safety": "read" if name.startswith(("client.find.", "client.sidebar.", "client.visibility.")) else "write",
        })

    return out


def main():
    fixture_dir = os.environ.get("DORAX_REX_FIXTURE_DIR", "").strip()
    if fixture_dir:
        rex_bin = "rex"
        server_actions = load_fixture_json(fixture_dir, "server_actions.json")
        clients = load_fixture_json(fixture_dir, "clients.json")
        sessions = load_fixture_json(fixture_dir, "sessions.json")
        client_actions = load_fixture_json(fixture_dir, "client_actions.json")
        app_client_id = None
        for c in (clients or {}).get("clients") or []:
            if (c.get("info") or {}).get("kind") == "app":
                app_client_id = c.get("client_id")
                break
        actions = build_catalog(rex_bin, server_actions, clients, sessions, client_actions, app_client_id)
        print(json.dumps({"actions": actions}))
        return

    rex_bin = find_rex_binary()
    if not rex_bin:
        raise SystemExit("Rex CLI not found")

    with ThreadPoolExecutor(max_workers=3) as pool:
        f_server = pool.submit(run_json, rex_bin, ["actions", "--json"])
        f_clients = pool.submit(run_json, rex_bin, ["client", "ls", "--json"])
        f_sessions = pool.submit(run_json, rex_bin, ["ls", "--json"])
    server_ok, server_actions = f_server.result()
    clients_ok, clients = f_clients.result()
    sessions_ok, sessions = f_sessions.result()
    if not all((server_ok, clients_ok, sessions_ok)):
        raise SystemExit("Rex catalog command failed")

    app_client_id = None
    for c in (clients or {}).get("clients") or []:
        if (c.get("info") or {}).get("kind") == "app":
            app_client_id = c.get("client_id")
            break

    client_actions = None
    if app_client_id:
        client_ok, client_actions = run_json(rex_bin, ["-C", app_client_id, "actions", "--json"])
        if not client_ok:
            raise SystemExit("Rex app-client catalog command failed")

    actions = build_catalog(rex_bin, server_actions, clients, sessions, client_actions, app_client_id)
    print(json.dumps({"actions": actions}))


if __name__ == "__main__":
    main()
