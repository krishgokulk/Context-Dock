---
name: rex
description: Headless control of Superlogical Rex sessions, tabs, panes, custom init.lua actions, and client palette commands via the rex CLI.
---

# Rex Headless Control

## Hierarchy
- **Session**: workspace group (`session:<uuid>`, label like `crisp-moor`)
- **Window**: tab inside a session
- **Block**: terminal pane (`block:<uuid>`)
- **Client**: connected Rex macOS app (`client:<uuid>`, `info.kind == "app"`)

## Core Commands
- `rex ls --json` — list sessions
- `rex client ls --json` — list connected clients (pick `info.kind == "app"` for `-C`)
- `rex actions --json` — list custom `init.lua` actions and server block actions
- `rex -C <client> actions --json` — list all Rex app Command Palette actions
- `rex do <lua_action>` — run a custom `init.lua` action headlessly
- `rex -C <client> do <action> [--args '<json>']` — run a Rex app action
- `rex capture -b <block>` — read screen output from a terminal pane

## Exit Codes
- `0`: success
- `1`: general error (check stderr for Remote Control requirement)
- `2`: invalid arguments
- `3`: target not found
- `4`: Rex server unavailable
