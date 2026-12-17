#!/usr/bin/env python3
"""Local stdio Model Context Protocol (MCP) server for Superlogical Rex.

Exposes Rex's local Unix-socket CLI (`rex`) as typed MCP tools so Context-Dock
(and any MCP client) can list/inspect Rex sessions, capture terminal panes,
discover custom init.lua actions, and open sessions/tabs without shell strings.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys


def find_rex_binary() -> str | None:
    home = os.path.expanduser("~")
    candidates = [
        os.path.join(home, ".local", "bin", "rex"),
        "/opt/homebrew/bin/rex",
        "/usr/local/bin/rex",
        os.path.join(
            home,
            "Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex",
        ),
        "/Applications/Rex.app/Contents/MacOS/rex",
    ]
    for path in candidates:
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return path
    return shutil.which("rex")


def run_rex(args: list[str], timeout: float = 8.0) -> tuple[bool, str]:
    rex_bin = find_rex_binary()
    if not rex_bin:
        return False, "Rex CLI ('rex') not found. Install Rex.app or run 'Install Rex for Agents' in Rex."
    try:
        proc = subprocess.run(
            [rex_bin] + args,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
        out = (proc.stdout or "").strip()
        err = (proc.stderr or "").strip()
        if proc.returncode != 0:
            return False, err or out or f"rex exited with status {proc.returncode}"
        return True, out or "{}"
    except subprocess.TimeoutExpired:
        return False, f"rex command timed out after {timeout}s"
    except Exception as exc:
        return False, str(exc)


def required_text(arguments: dict, name: str) -> tuple[str | None, str | None]:
    value = arguments.get(name)
    if not isinstance(value, str) or not value.strip():
        return None, f"Missing required argument '{name}'."
    if any(ord(char) < 32 for char in value):
        return None, f"Argument '{name}' contains control characters."
    return value.strip(), None


def rex_target_args(arguments: dict, block_name: str = "block") -> tuple[list[str] | None, str | None]:
    block, error = required_text(arguments, block_name)
    if error:
        return None, error
    args = ["-b", block]
    host = arguments.get("host")
    if host is not None:
        if not isinstance(host, str) or not host.strip() or any(ord(char) < 32 for char in host):
            return None, "Argument 'host' must be a non-empty host without control characters."
        args = ["-S", host.strip()] + args
    return args, None


TOOLS = [
    {
        "name": "list_rex_sessions",
        "description": "List active Rex terminal sessions on this Mac (JSON).",
        "inputSchema": {
            "type": "object",
            "properties": {},
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
        },
    },
    {
        "name": "inspect_rex_session",
        "description": "Inspect tabs (windows), split panes (blocks), focus, and connected clients for a Rex session.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "session": {
                    "type": "string",
                    "description": "Session ID or label (e.g. 'session:...' or session label).",
                }
            },
            "required": ["session"],
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
        },
    },
    {
        "name": "get_rex_pane_output",
        "description": "Read the screen and scrollback text of a Rex terminal pane (block).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "session": {
                    "type": "string",
                    "description": "Optional session ID or label holding the block.",
                },
                "block": {
                    "type": "string",
                    "description": "Block ID (e.g. 'block:...') to capture.",
                },
                "max_lines": {
                    "type": "integer",
                    "description": "Maximum trailing lines to return (default 120).",
                },
            },
            "required": ["block"],
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
        },
    },
    {
        "name": "list_rex_actions",
        "description": "List server and custom init.lua actions configured in Rex.",
        "inputSchema": {
            "type": "object",
            "properties": {},
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
        },
    },
    {
        "name": "list_rex_hosts",
        "description": "List local and saved remote Rex hosts and their reachability.",
        "inputSchema": {
            "type": "object",
            "properties": {},
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
        },
    },
    {
        "name": "create_rex_session",
        "description": "Create a new Rex session headlessly with an optional working directory.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "label": {
                    "type": "string",
                    "description": "Session name/label.",
                },
                "cwd": {
                    "type": "string",
                    "description": "Optional working directory path.",
                },
            },
            "required": ["label"],
        },
        "annotations": {
            "readOnlyHint": False,
            "destructiveHint": False,
        },
    },
    {
        "name": "create_rex_window",
        "description": "Open a new terminal tab (window) in an existing Rex session.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "session": {
                    "type": "string",
                    "description": "Target session ID or label.",
                },
                "name": {
                    "type": "string",
                    "description": "Name for the new tab.",
                },
                "cwd": {
                    "type": "string",
                    "description": "Optional working directory path.",
                },
            },
            "required": ["session", "name"],
        },
        "annotations": {
            "readOnlyHint": False,
            "destructiveHint": False,
        },
    },
    {
        "name": "send_to_rex_pane",
        "description": "Send one explicit text payload to an immutable Rex block UUID; optionally bind a saved remote host.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "block": {"type": "string", "description": "Immutable Rex block UUID."},
                "text": {"type": "string", "description": "Exact text to send."},
                "host": {"type": "string", "description": "Optional saved remote host for Rex -S binding."},
            },
            "required": ["block", "text"],
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False},
    },
    {
        "name": "run_in_rex_pane",
        "description": "Run one explicit command in an immutable Rex block and wait for Rex to report completion.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "block": {"type": "string", "description": "Immutable Rex block UUID."},
                "command": {"type": "string", "description": "Exact command to run in the pane."},
                "host": {"type": "string", "description": "Optional saved remote host for Rex -S binding."},
            },
            "required": ["block", "command"],
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False},
    },
]


def handle_call(name: str, arguments: dict) -> tuple[bool, str]:
    if name == "list_rex_sessions":
        return run_rex(["ls", "--json"])

    if name == "inspect_rex_session":
        session = str(arguments.get("session") or "").strip()
        if not session:
            return False, "Missing required argument 'session'."
        return run_rex(["session", "inspect", session, "--json"])

    if name == "get_rex_pane_output":
        block = str(arguments.get("block") or "").strip()
        if not block:
            return False, "Missing required argument 'block'."
        session = str(arguments.get("session") or "").strip()
        max_lines = int(arguments.get("max_lines") or 120)
        cmd = ["capture"]
        if session:
            cmd += ["-s", session]
        cmd += ["-b", block, "--trim"]
        ok, output = run_rex(cmd, timeout=10.0)
        if not ok:
            return False, output
        lines = output.splitlines()
        if max_lines > 0 and len(lines) > max_lines:
            lines = lines[-max_lines:]
        return True, "\n".join(lines) if lines else "(empty pane)"

    if name == "list_rex_actions":
        return run_rex(["actions", "--json"])

    if name == "list_rex_hosts":
        return run_rex(["hosts", "--json"])

    if name == "create_rex_session":
        label = str(arguments.get("label") or "").strip()
        if not label:
            return False, "Missing required argument 'label'."
        cwd = str(arguments.get("cwd") or "").strip()
        cmd = ["new", label, "--json"]
        if cwd:
            cmd += ["-c", os.path.expanduser(cwd)]
        return run_rex(cmd)

    if name == "create_rex_window":
        session = str(arguments.get("session") or "").strip()
        tab_name = str(arguments.get("name") or "").strip()
        if not session or not tab_name:
            return False, "Missing required arguments 'session' and 'name'."
        cwd = str(arguments.get("cwd") or "").strip()
        cmd = ["window", "new", tab_name, "-s", session, "--json"]
        if cwd:
            cmd += ["-c", os.path.expanduser(cwd)]
        return run_rex(cmd)

    if name == "send_to_rex_pane":
        target, error = rex_target_args(arguments)
        text, text_error = required_text(arguments, "text")
        if error or text_error:
            return False, error or text_error
        return run_rex(["send", *target, text])

    if name == "run_in_rex_pane":
        target, error = rex_target_args(arguments)
        command, command_error = required_text(arguments, "command")
        if error or command_error:
            return False, error or command_error
        return run_rex(
            ["run", *target, "--split", "right", "--wait", "--", "/bin/sh", "-lc", command],
            timeout=30.0,
        )

    return False, f"Unknown tool: {name}"


def send_response(msg_id, result=None, error=None) -> None:
    payload: dict = {"jsonrpc": "2.0", "id": msg_id}
    if error is not None:
        payload["error"] = error
    else:
        payload["result"] = result
    sys.stdout.write(json.dumps(payload) + "\n")
    sys.stdout.flush()


def main() -> None:
    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except Exception:
            continue

        msg_id = req.get("id")
        method = req.get("method")
        params = req.get("params") or {}

        if msg_id is None:
            # JSON-RPC notification (e.g. notifications/initialized)
            continue

        if method == "initialize":
            send_response(
                msg_id,
                result={
                    "protocolVersion": "2024-11-05",
                    "capabilities": {"tools": {"listChanged": False}},
                    "serverInfo": {"name": "rex-local-mcp", "version": "1.0.0"},
                },
            )
        elif method == "tools/list":
            send_response(msg_id, result={"tools": TOOLS})
        elif method == "tools/call":
            tool_name = str(params.get("name") or "")
            tool_args = params.get("arguments") or {}
            if not isinstance(tool_args, dict):
                tool_args = {}
            ok, text = handle_call(tool_name, tool_args)
            send_response(
                msg_id,
                result={
                    "content": [{"type": "text", "text": text}],
                    "isError": not ok,
                },
            )
        elif method == "ping":
            send_response(msg_id, result={})
        else:
            send_response(
                msg_id,
                error={"code": -32601, "message": f"Method not found: {method}"},
            )


if __name__ == "__main__":
    main()
