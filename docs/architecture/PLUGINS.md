# Plugins and `.doraxpack` v3 Packs

Architecture truth for the unified DoraX extension, App Pet, Web-App, and CLI pack system (updated
2026-11-26). Original design (archived): `docs/history/specs/2026-09-15-plugins-design.md`. Current
specifications:
- `docs/superpowers/specs/2026-11-05-streamline-settings-and-extensions.md`
- `docs/superpowers/specs/2026-11-26-doraxpack-v3-master-architecture-plan.md` (`.doraxpack` v3 Unified
  Master Architecture Plan: `commands[]`, `tools/`, `hooks/` with Swift pre-filters, `$DORAX_CONTEXT`,
  `dorax.*` sources, Keychain `preferences[]`, Web-App `domains`, Dynamic Notch Live Activities, and
  Animated Dock/Sheet Glow)

## Native Core vs. `.doraxpack` v3 Boundary

DoraX owns core macOS surfaces natively (`Clipboard`, `Windows`, `Finder` file submodes & Vision OCR,
`MediaPlayerObserver` Now Playing in Notch Page 0, `Quick Note`, `Drop Shelf` in Notch Page 1,
`Inline Calculator / Units / Dates / World Clock`, `Emoji & Symbols`, and core hardware toggles
`Wi-Fi` / `Bluetooth` / `Volume` / `Keep Awake`). Packs extend DoraX with **Global dashboards**,
**App integrations** (`Notes`, `Mail`, `Spotify`), **Web-App integrations** (`YouTube`, `Linear`,
`GitHub`), and **CLI wrappers** (`brew`, `docker`, `gh`) without duplicating native primitives.

## What a plugin / pack is (`.doraxpack` v3)

A **`.doraxpack` v3** folder (`Services/Plugins/DoraxPackV3.swift` + `DoraxPackV2.swift` loader) is the
**single canonical package format** in DoraX across all three scopes — **Global** (`scope.apps` &
`scope.domains` empty), **App** (`scope.apps` / `bundle_id` set), and **Web-App** (`scope.domains` set):

```text
<pack-id>.doraxpack/
├── pack.json              # Manifest: metadata, bundle_id/scope/target_app, permissions, commands, action_catalogs, menu_preconditions, capabilities, cli_tools, utcp_endpoints, mcp_servers, extension_hooks
├── AGENT.md               # App Pet constitution: route priorities, behavioral rules, NEVER rules
├── modes.json             # Optional /mods presets (loaded into AppPetManifestRegistry)
├── commands/              # v3 list/grid/form/instant/action_catalog scripts (.py|.sh)
├── skills/
│   └── <skill-name>/
│       └── SKILL.md       # Claude Code-compatible SKILL.md (frontmatter + procedural know-how)
├── scripts/
│   └── <helper>.py|.sh    # Inspectable helper scripts (arrive chmod 0644 until owner approves)
└── page_scripts/          # Optional JS snippets executed via Context-DockExtension bridge
    └── <hook>.js
```

In `pack.json`, a pack declares any subset of:

- `scope` / `bundle_id` / `target_app` — `scope: { "surfaces": ["global", "appPet"], "apps": ["<bundleId>"], "domains": [] }` (v3) or `target_app` (v2 compatibility), `domains` (e.g. `["youtube.com", "youtu.be"]`) for a Web-App pack, or `"global"` for Global Context. When the matching App or Web-App URL is frontmost, Global Context automatically elevates the pack's commands and skills under `Contextual — <Name>`; when in the background, its commands remain searchable globally by name/keyword.
- `commands`, `action_catalogs`, `menu_preconditions`, `capabilities` & `actions` — v3 interactive boards (`commands/`), dynamic action discovery (`action_catalogs`), smart menu gating (`menu_preconditions`), and named tools (`shell`, `scriptFile`, `cli`, `applescript`, `jxa`, `menubar`, `urlScheme`, `shortcut`, `http`, Notch hooks `notch.notify` / `notch.wing` / `notch.timer` / `notch.record`, or built-ins `copy`, `open`, `reveal`, `paste`, `push:<view>`, `set`), each with a declared `safety` / `risk`, optional shortcut, and optional `sandbox` (`container` micro-VM, PR #481).
- `cli_tools` — embedded (`.app/Contents/MacOS/<binary>`) or PATH CLI binaries executed strictly as **argv, never a shell string**.
- `utcp_endpoints` — zero-daemon OpenAPI / UTCP HTTP endpoints executed directly by `UTCPDirectExecutor`.
- `mcp_servers` — `stdio` or Streamable `HTTP + SSE` MCP servers managed in `MCPServerManager` (with bearer tokens stored in Keychain, never JSON).
- `extension_hooks` — declarative browser/app extension scripts (`page_scripts/*.js`) with `url_matches`, `exclude_sensitive_urls`, and `safety`, registered in `ExtensionHookRegistry` (`Services/SafariExtensionHookRegistry.swift`, PR #478) and executed by `Context-DockExtension`.
- `views` & `data` — any subset of `icon`, `widget`, `panel` (full `680×440` Result Sheet with `<` Back, top-right filter/mode dropdown, colored row tags, metric accessories, Split Markdown + Right Metadata Sidebar, Visual Swatch Grids, Forms, Gauges, and searchable `⌘K` Actions popover), `window`, and `notch` (`PluginNotchView`: `wing` 44×32 pt badge + `page` 314×96 pt strip + live timer/recording hooks in the Dynamic Island Notch, PR #480).
- `appearance` / `style` — optional accent `#HEX` tint and Dock / Result Sheet glow animation (`soft`, `off`, `ambient`, `pulse`, `orbit`, `burst`) rendered via `DockAuraEngine`.
- `inputs` — `query`, `selection.*`, `clipboard.*`; satisfied inputs decide where it appears.
- `agent` — references `AGENT.md`, `modes.json`, `skills/*/SKILL.md`, and `tools` ⊆ capabilities/actions.
- `permissions` — declared, shown at install, gated at first run.

## First-Party Dogfooded `.doraxpack` v3 Bundles (`Packs/`)

All 25 first-party bundles in `Packs/` use `schema_version: 3` (retaining `format_version: 2` compatibility) and load on startup via `FirstPartyPacks.swift` & `DoraxPackV3Registry.swift`. Representative examples:
- `Packs/Finder.doraxpack` (`dorax.files` command, `#38BDF8` soft aura)
- `Packs/Safari.doraxpack` (`dorax.browser.tabs` + history/bookmarks/reading-list commands + `page_scripts/extract-article-and-links.js`)
- `Packs/Mail.doraxpack` (`dorax.notifications` command)
- `Packs/IINA.doraxpack` (`dorax.nowPlaying` command)
- `Packs/Antigravity.doraxpack` (`git status -sb` strict argv `mode: cli` command)
- `Packs/Rex.doraxpack` (headless Unix-socket `rex` CLI sessions/tabs/actions, live `action_catalogs`, and `menu_preconditions`, PR #531)
- `Packs/ProcessMonitor.doraxpack` (flagship `.doraxpack` v3 reference pack: `list`, `grid`, `form`, `notch`, `tools/`, `hooks/`, Keychain/UserDefaults `preferences[]`, split detail + destructive confirmation)
- Plus 18 domain/system v3 packs (`AppleIntelligence`, `YouTube`, `GitHub`, `Homebrew`, `Spotify`, `Obsidian`, `Tailscale`, `WhatsApp`, `Claude`, `ChatGPT`, `Messages`, `Notes`, `GoogleDrive`, `SystemUtilities`, `CurrencyConverter`, `FocusShortcuts`, `Wallpapers`, `Screenshots`).

## Atomic Binding Contract (`StorePackInstaller.installV2`)

Installing or saving a `.doraxpack` binds every resource atomically into existing stores without
creating a new registry (`StorePackInstaller.swift`, completed in Task U8c):

1. `pack.json` → `PluginRegistry` (views, search keywords, widgets, notch views) + `CapabilityRegistry` (via `PluginCapability.make`).
2. `capabilities` / `actions` → `AppAdapterManager` (when `target_app` is an app) or `SystemCommandsRegistry` (when global).
3. `cli_tools` → `TerminalPackageManager` (linked to `target_app.bundle_id`).
4. `utcp_endpoints` → `APIConnectionStore` & `UTCPToolBridge`.
5. `mcp_servers` → `MCPServerManager` (scoped to `target_app.bundle_id`).
6. `skills/*/SKILL.md` → `SkillStore` (scoped to `target_app.bundle_id` or `generalChat`).
7. `AGENT.md` → `AppAgentProfileStore` (merged cleanly, preserving user edits).
8. `modes.json` → `AppPetManifestRegistry` (powers `/mods`).
9. `extension_hooks` → `ExtensionHookRegistry` + `CapabilityRegistry` (hot-loaded by `Context-DockExtension`).

## Rules

- **Global Context stays search.** A plugin is something Global Context finds and launches;
  typing filters a `panel` plugin, it never converses. Conversation with a plugin happens in
  General Chat or in the dock / corner **chat mode**.
- **One renderer, many hosts.** `PluginRenderer` takes `HostTraits` (presentation, width
  class, keyboard owner, live budget). Dock sheet, corner panel, dock strip, Dynamic Island Notch,
  detached window and the Creator preview all render the same tree. No host may fork a component.
- **Corner size is pure.** A plugin's height in the corner is a function of manifest + traits.
  Never measured.
- **Plugins are adapters on the shared harness.** Their `tools` register in `CapabilityRegistry`
  and `AppAdapterManager`; their skills go through `SkillScope`; approval goes through
  `AICapabilityApprovalCenter`. No second agent system.
- **Skills steer, never grant.** `tools` and approval are enforced after the model answers.
- **Scripts are visible, dry-run tested and gated.** Shown in the Creator, the `OwnerReviewCard`
  (`AgenticAIPackBuilder.swift`, PR #477) and the detail view. Scripts arrive non-executable (`0644`)
  until approved. Anything beyond read prompts on first run.
- **Extensions in Settings (#35 / PR #522):** Consolidated under `Settings ▸ Apps & Integrations` with
  three segmented tabs: `Apps & Integrations` (per-app Tools & Skills, Connections, `AGENT.md`, and Access & Permissions), `Packs`
  (with `+ Create Pack` powered by `AgenticAIPackBuilder`), and `MCP Servers` (global and app-linked stdio / HTTP+SSE servers).
- **The Creator is a 4-stage agentic pack authoring mode** (`AgenticAIPackBuilder`), not a separate window.
- **One Entity = One Living `.doraxpack` v3 Pack + Copy-on-Write Upgrades (`DoraxPackV3EditorService` / `DoraxPackV3AIArchitect`):** Shipped packs stay read-only in `Packs/`. Upgrading or merging commands into any pack copies-on-write into `~/Library/Application Support/Context-Dock/plugins/v3/<id>.doraxpack`, saves timestamped rollback snapshots under `plugins/v3/.backups/<id>/`, validates via `DoraxPackV3Validator`, and rolls back automatically on error.
- **Native Apple Intelligence Pack Runtime (`DoraxAppleIntelligenceRunner`):** `dorax.appleIntelligence.*` native sources run macOS `FoundationModels` (`SystemLanguageModel.default`) directly on-device for Proofread, Rewrite, Tone, Summarize, Key Points, List, Table, Writing Tools Form, and Ask — zero external API keys required.
- **Raycast Script & Extension Importer (`RaycastImporter`):** Deterministically converts `@raycast.*` Script Commands (`.sh`, `.py`, `.applescript`) and maps Raycast Store/GitHub/local extensions into standalone `.doraxpack` v3 packs or merges them into existing packs inside `ExtensionStudioBoardCard` (`suggests` auto-merge when an existing pack matches, namespaces standalone IDs as `raycast-<slug>` to avoid collisions, offers explicit **Import Scope** selection across `Global Only`, `Global + Frontmost App`, `Frontmost App Only`, and `Website Domain`, maps Raycast `arguments[]` -> `formFields[]`, `menu-bar` -> `.notch`, command + root `preferences[]` including `dropdown`/`checkbox`/`default`, `tools[]` -> `@pack` `DoraxPackTool`, and `ai.instructions` -> `AGENT.md`/`SKILL.md`, and synthesizes native Python 3.9 commands via AI from `package.json` + source snippets).
- **Selected-AI Execution & Required Preferences Gate (`DoraxPackV3Runtime`, `DoraxPackV3SheetView`):** `dorax.ai` sources, `mode == .ai` commands, and script-emitted `{"ai_prompt", "ai_system"}` payloads execute through the user's selected AI provider (`AppSettings.shared.selectedAIProvider`) via `PanelAssistant.ask` with on-device Apple Intelligence fallback; `DoraxRequiredPreferencesView` prompts inline on first run whenever required Keychain preferences are unset.

- **Unified Raycast-Style Extension Header (`ExtensionHeaderBarState`):** Stepping into any extension (`.doraxpack` v3, Global Extension, Global Command, Clipboard, or Plugin) replaces the prompt bar chrome cleanly inside one shared shell: left `[<]` back button + tinted icon + extension title (+ item count capsule), clean filter input placeholder, and right single-chevron filter dropdown (`.menuIndicator(.hidden)`) + refresh spinner/button — hiding the running apps strip, pin button, and redundant inner sheet headers.
- **Media Thumbnails & Native Folder/File Pickers (`DoraxPackMediaHelpers`):** `.doraxpack` v3 supports `directory`/`file` preferences, `thumbnail_path` grid cards, `icon_path` real app/file icons, `detail.image_path` preview banners (downsampled via `CGImageSource` cache), inline keyboard-navigable `DoraxInlineActionsDrawer` (`→` / `⌘K` / `↑↓` / `↵` / `Esc`), and `pick_folder` / `pick_files` / `refresh` / `run` drill-down item actions.

## Code homes

```
Packs/                25 first-party .doraxpack v3 bundles (Finder, Safari, Mail, IINA, Antigravity, Rex, ProcessMonitor, AppleIntelligence, YouTube, GitHub, Homebrew, Spotify, Obsidian, Tailscale, WhatsApp, Claude, ChatGPT, Messages, Notes, GoogleDrive, SystemUtilities, CurrencyConverter, FocusShortcuts, Wallpapers, Screenshots)
Services/Plugins/     DoraxPackV3, DoraxPackV3EditorService, DoraxAppleIntelligenceRunner, DoraxContextBridge, DoraxPackV3Runtime, DoraxPackHookDispatcher, LegacyPluginCleanup, DoraxPackV2, FirstPartyPacks, StorePackInstaller, manifest, schema, registry, migration, runner
Services/             SafariExtensionHookRegistry, SafariEscalationPolicy, NotchPinStore
UI/Plugins/           ExtensionHeaderBarState, DoraxPackMediaHelpers, DoraxPackV3SheetView, renderer, HostTraits (incl. notchWing/notchPage), sizing, components/, window, creator workspace
UI/                   DockAuraEngine, NotchQuickActionsView, DynamicNotchLiveActivityView, ExtensionStudioBoardCard, ExtensionStudioPackFlows
AI/PluginAuthoring/   DoraxPackV3Authoring, RaycastImporter, AgenticAIPackBuilder, AIPackSynthesizer, PluginAuthoringEngine, PluginAuthoringPrompt
```

## Connecting a third-party app headless — worked example: Rex (shipped, PR #531)

Status: **shipped in `Packs/Rex.doraxpack` (PR #531).** Rex (Superlogical, `com.superlogical.rex`) is a
terminal multiplexer: session › window (tab) › block (pane). It is the reference case for "an app
DoraX drives without clicking its UI". Sources: `/Applications/Rex.app/Contents/Resources/Rex.sdef`,
public docs `https://www.superlogical.com/rex/docs` (`automate/cli.md`, `automate/server-api.md`,
`reference/cli.md`, `reference/api.md`, `customize/custom-ui.md`).

### What Rex exposes (ranked by our lane rule: data lane first, menu clicks last)

| Surface | What it gives DoraX | Lane |
|---|---|---|
| `rex` CLI (`$REX_BIN_DIR` / `Rex.app` bundle) | `rex ls --json`, `rex new LABEL -- CMD`, `rex run --split right --wait -- CMD`, `rex send -b B 'text'`, `rex capture -b B` (read a pane's screen), `rex actions --json`, `rex hosts list --json`. Exit codes 0/1/2/3 (target not found)/4 (server down). | data (headless) |
| `rex api call <method> '<json>'` | Raw server API: `session.list`, `session.create`, `session.new_split`, `com.superlogical.terminal.format` (screen text), `.pwd`, `.title`. `rex api list --json` enumerates methods. | data (headless) |
| AppleScript (`Rex.sdef`) | `sessions`, `hosts`, `actions` (id/name/category/summary); `run command "make test" at "/path"`, `new session named … running …`, `show`, `perform "pane.split.right"`. | data (app must be running) |
| Lua `init.lua` actions | User-defined `rex.action{…}` → callable as `rex do <name> k=v` and discovered dynamically via `action_catalogs`. | data |
| Menu bar | Last resort only; gated by `menu_preconditions` (`requires: "window"` / `"selection"`). | UI |

Headless: the personal Rex server (`Rex Server.rex` helper) listens on a **local Unix socket only**
and autostarts on any `rex` command — no GUI, no TCP port, no token. Remote hosts go over SSH or
Rex's Tailscale integration; DoraX never exposes the server. App-changing CLI calls need Rex's
**Remote Control** setting on — surfaced cleanly rather than failing silently.

### The shipped pack: `Packs/Rex.doraxpack`

```text
Rex.doraxpack/
├── pack.json     bundle_id com.superlogical.rex; action_catalogs (commands/catalog.py), menu_preconditions,
│                 commands (list-sessions.py, list-all-commands.py), capabilities, cli_tools: rex
├── AGENT.md      prefer `rex … --json`; never `rex send` into a block the user did not name;
│                 never expose the server (no --allow-anonymous); remote host = user-saved only
├── modes.json    /mods presets for read-only Ops vs approval-gated command execution
├── commands/     catalog.py (live action catalog), list-sessions.py, list-all-commands.py
└── skills/rex/SKILL.md   target syntax (id > label > position > short id), exit codes, examples
```

Capabilities and their effect class (`ToolEffect`, #505):

| Capability | Command | Effect |
|---|---|---|
| `rex.sessions` | `rex ls --json` | read |
| `rex.hosts` | `rex hosts list --json` | read |
| `rex.actions` | `rex actions --json` | read |
| `rex.read_pane` | `rex capture` | read (output may hold secrets → private-context rules, Task #37) |
| `rex.new_session` | `rex new` | write, approval |

Binding uses the Atomic Binding Contract above: `cli_tools` → `TerminalPackageManager`,
capabilities → `AppAdapterManager`, `action_catalogs` → live per-app & Global actions,
`menu_preconditions` → smart menu availability, `skills` → `SkillStore`, `modes.json` → `AppPetManifestRegistry`.
Rex's community MCP (`https://www.superlogical.com/rex/community-mcp`) is an OAuth 2.1 docs & Discord search server
(offered in `Settings ▸ Apps & Integrations ▸ MCP Servers` as `"superlogical"` with 1-click browser OAuth sign-in),
while `Packs/Rex.doraxpack/scripts/rex-mcp.py` provides a local `stdio` MCP bridge (`rex-local`) over the `rex` CLI.

The same recipe fits any app: find its CLI/API/scripting dictionary (`sdef`), map each verb to a
capability with an effect, declare live `action_catalogs` and `menu_preconditions`, put the rules in
`AGENT.md`, and ship a skill; menus only when nothing else.

## User-made side panes ("mods" panes) — spec for approval (proposed, 2026-12-02)

Status: **not built; needs owner approval.** Today `modes.json` only changes *how the Pet behaves*
(`/mods` presets). The ask: a user-created pane that stays beside the chat and updates, like
Claude's mods panes or Rex's custom UI.

- **Declared, not coded.** A pack adds `views.pane` = `{ "title", "source": <capability id>,
  "refresh": "manual" | "<seconds>" | "on_turn", "layout": list|grid|markdown|metrics }`. It reuses
  `PluginRenderer` with a new `HostTraits` presentation `.sidePane` — no new renderer, per
  "One renderer, many hosts".
- **Source is a read capability only.** A pane can never call a write capability; actions on rows
  go through the normal approval path (`AICapabilityApprovalCenter`). Example: Rex pane =
  `rex.sessions` list, row action "Show output" → `rex.read_pane`.
- **Lives inside the one shell.** Shown as a trailing column of the Corner chat (App Pet / Combined
  Chat), toggled from `/mods`; it is not a separate floating window (Unified Dock Surface rule).
  Height follows the chat's height ceiling; width class `narrow`.
- **Made by the Creator.** "Add a pane that shows …" in the Upgrade flow emits a
  `DoraxPackV3Patch` adding `views.pane` + its read capability; preview renders `.sidePane` live.
- Open questions: max refresh rate (battery), one pane per Pet or several, pane state persisted
  per Pet or per conversation.

## How the AI extension creator works (today)

`Settings ▸ Apps & Integrations ▸ Packs ▸ + Create Pack` and Extension Studio
(`UI/ExtensionStudioBoardCard.swift`, `UI/ExtensionStudioPackFlows.swift`, shared Creator parity in PR #530):

1. **Build** — `AgenticAIPackBuilder` runs 4 stages: (1) local introspection of the app — bundle,
   URL schemes, scripting dictionary — offline, 0 tokens; (2) authorized online research, cached per
   bundle id + app version; (3) deterministic channel ranking (CLI/API before URL scheme before
   menus); (4) `AIPackSynthesizer` writes the pack, dry-runs read-only, shows the `OwnerReviewCard`.
   Scripts arrive `0644`. Shared authoring state and save coordination keep drafts consistent across
   both hosts with busy guards, failure preservation, and Notch-pin migration on rename (PR #530).
2. **Upgrade** — `UpgradePackStudioLeftView`: type an instruction ("add a Rex sessions command"); the
   AI produces a `DoraxPackV3Patch`, shown in `UpgradePatchReviewCardView`; on accept
   `DoraxPackV3EditorService` copies-on-write to `plugins/v3/<id>.doraxpack`, snapshots to
   `.backups/`, validates, and rolls back on error.
3. **Import** — `RaycastImporter` converts Raycast script commands/extensions into packs or merges
   them into a matching pack.

For a new app like Rex, the Creator reads the app's `sdef` and `--help`/docs links, proposes the
capability table above with `ToolEffect` classifications, asks only what it cannot infer (which
commands may write, whether remote hosts are allowed), and emits the pack for review.
