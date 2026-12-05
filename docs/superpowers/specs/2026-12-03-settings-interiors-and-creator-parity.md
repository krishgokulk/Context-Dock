# Settings interiors and extension creator parity

Status: completion under verification in draft PR #530. The sidebar, Connections and initial Studio host shipped in merged PR #522. Keep the eight-section sidebar and existing preference keys; the checklist below remains the acceptance contract.

## Implementation status

Follow-up #530 shares generated payloads and the manifest model across both Creator hosts, coordinates saves, keeps command/selection IDs, surfaces persistence errors, refuses incomplete mode fallthrough, and guards replacement during asynchronous work. It reuses canonical command execution and migrates Notch pins on rename. Settings work addresses narrow integration detail, source/action navigation, displayed-key shortcut search, named Advanced sections, launcher preview and targeted maintenance confirmation/results. Safe hand-check tooling uses General Chat by default and captures the exact app-reported Corner window.

Verification (2026-12-05): independent code review found no remaining blockers in the reviewed save/handoff paths. Full combined CI passed, as did 47 affected local regression tests. Renewed development profiles allowed the canonical signed launch. Six centre/bottom General/Global tooling states passed. All eight Settings pages were inspected in dark mode; General, Appearance, Search Sources and the integration browser were also inspected in light mode. Shortcut-key filtering, menu-cache inspection, maintenance confirmation/cancel, and two-way Creator draft handoff/discard were verified live. Fixture persistence, stable identity, failure preservation, v3 editing and Notch migration are covered by offline tests. The full local gate passed (`./scripts/check.sh --full`: 4,056 passed, zero failed/skipped); screenshots remain local pending publication approval.

First slice on draft PR #522: General uses one Launch at Login row; version information remains in About and Updates. Standard Settings headers align to the content rail. AI Providers opens details without changing the active provider and exposes a separate Set as Default action. The full window's Creator now hosts the guided Studio used by the Corner, with an Advanced Manifest Editor entry point for compatibility.

The fresh Debug build passed. VoiceOver and a complete minimum-size/light-mode matrix have not been claimed; the upcoming #40 accessibility pass must cover them. At the default full-window size, the existing toolbar abbreviates Plugin Creator as “Plugin Cr…”. Creator content and launcher controls were visible without clipping. Browser import correctly reports missing Safari Full Disk Access on this Mac; no permission was granted or private browser content imported for this check. No live provider request, script execution or owner-conversation modification was needed.

## Evidence and references

The owner’s screenshots show inconsistent control density, a duplicate Launch at Login label, and a full-window Creator that starts in raw manifest editing. The duplicate label is in General: a labeled SettingsPageRow embeds the already labeled LaunchAtLoginToggle. Fix the presentation at that call site while preserving the existing login-item behavior.

Launcher creation renders ExtensionStudioBoardCard inside CornerDockWindow. The full window hosts PluginCreatorPane, reached through GeneralChatWindowController.showCreator from Packs and older Settings links. These are separate views with distinct state and save paths. The launcher Studio offers target and pack flows, while the window exposes PluginCreatorModel and a starter manifest. This establishes a code-level difference. It does not establish which operations fail in a live session.

- [Apple Settings guidance](https://developer.apple.com/design/human-interface-guidelines/settings) informs native controls, system permission handoffs, and stable navigation.
- [Apple Materials](https://developer.apple.com/design/human-interface-guidelines/materials) informs the split between navigation and quiet content surfaces.
- [Raycast Settings](https://manual.raycast.com/settings) informs shortcut search and contextual command configuration.
- [Finder Settings](https://support.apple.com/guide/mac-help/change-finder-settings-on-mac-mchlp2803/mac) and [Safari Settings](https://support.apple.com/en-euro/guide/safari/ibrwcd8bc28e/27.0/mac/27) inform the separation of everyday behavior, extensions, privacy and advanced controls.
- [VS Code Settings](https://code.visualstudio.com/docs/configure/settings) informs searchable individual settings and clear scope labels.
- Owner screenshots of Melon and Codex inform row density, connection status and list/detail hierarchy.
- [Paul Solt’s supplied article](https://x.com/PaulSolt/article/2042716870512353294) could not be read directly. [The referencing ASM issue](https://github.com/luongnv89/asm/issues/315) describes it as a Swift and Apple-platform skills roundup. Treat it as a tooling lead. Use the existing macOS SwiftUI, AppKit, Liquid Glass and testing skills with this repo’s signed build scripts.

## Interior design

Keep one Settings window and the current sidebar labels, order, and search. Use a single title aligned with the content rail. Preferences use compact native rows; catalogs use searchable list/detail; editors use a focused pane or sheet. Use a trailing control with one accessible label, optional one-line purpose, and text status when state matters. Use system colors and visible focus. Leave glass to navigation and controls where the system applies it. Put advanced controls behind clear section links or disclosures. Keep one data owner for every preference and preserve stable stored keys and routes.

| Page | Default experience and ownership |
| --- | --- |
| General | Startup, menu bar, ordinary Dock behavior, and clipboard basics. Remove duplicate labels and move release information into About & Updates. Review each “Layers” toggle against its real owner before moving it; experimental controls belong in Labs. |
| Appearance | Start with System/Light/Dark and one preview of the existing launcher surface; group position, content, and material by the surface they change. Existing preference values remain authoritative. |
| Shortcuts | Search actions and key equivalents, distinguish editable global bindings from built-in navigation, show conflicts where the existing registration can detect them, and keep capture location a secondary control. |
| Search & Actions | Separate sources, commands, and selection/media actions. Keep workflow links contextual. Browse and configure the same command records used by Global Context and the Corner. |
| AI Providers | Show the active provider and its readiness first. Opening another provider’s details must not switch the default. Explicit default action; setup, model, and test live in details. Put the global prompt in an AI preferences section below provider choice. |
| Apps & Integrations | Keep Apps and Packs distinct. App detail keeps Tools & Skills, Connections, Agent, and Access & Permissions. Connections retains both MCP and UTCP/OpenAPI with app ownership visible; registration is distinct from tested readiness. Packs puts Installed/Browse and Create up front, with enablement and removal on the selected pack. |
| Privacy & Permissions | Show macOS grants, DoraX policy, and what is sent to cloud providers as distinct concepts. Keep browser import and Safari extension status separate. Surface the next action and last successful import. Display OS state without prompting until the user requests access. |
| Advanced | Put diagnostics, storage/backups, cache tools and Labs behind clearly named sections. Pair destructive maintenance with a targeted confirmation and result. |

## Creator contract

Use Extension Studio as the canonical guided authoring experience. Each entry point supplies an intent (create or edit, optional target and stable pack/command identity). Corner, full-window Creator mode, and Settings > Packs present the same workflow, state model, and validation. Host presentation owns width, focus, and dismissal only. Keep the full-window Creator in its existing window mode and the launcher Studio inside the Corner. Use the existing manifest editor as an advanced step, with the same preview renderer and validation when either host opens it.

- Reproduce with the same local fixture before extracting. Record entry, target choice, draft, preview, validation, save result and where the command appears. Cover create, edit, Cancel with unsaved edits, invalid input and reopening an existing pack. Never use owner data, API credentials or active chat for fixtures.
- Keep supported Studio targets: global command, selection action, app plugin/pack and Notch action wherever enabled by existing gates. Edit by stored identity. Route current v3 packages through the registry/editor/validator and existing copy-on-write path. Preserve legacy manifest editing via the existing compatibility path and keep a fixture for it. Do not silently migrate saved definitions.
- Share one draft per open authoring session. An explicit handoff between hosts preserves the draft and target; opening a different item with unsaved changes requires a choice to keep editing or discard. Errors preserve the draft. Save is idempotent while in progress and surfaces validation or installation failures in place.
- Use existing command/capability registries and approval rules. Preview does not execute scripts. Tool availability, ownership and permission checks remain downstream of authoring. General Chat keeps its own transcript and scope; entering Creator does not open or alter an App Pet conversation.

## Work order and acceptance

1. Baseline: inventory visible and legacy routes from SettingsDetailView and SettingsRouteResolver, capture the eight existing panes and both Creator hosts, then reproduce parity with fixtures. Keep this evidence separate from design assumptions.
2. Fix the duplicated control and agree the native row, section, list/detail and editor patterns using General, Privacy and Connections as references. Apply across all eight interiors, keeping existing search and deep links.
3. Unify Creator presentation and save coordination around Studio. Verify local fixtures for Global, selection, app-targeted packs, Notch when enabled and legacy editing. Exercise a failed save and reopening in both hosts. Verify the installed record has the same ID and scope through both.
4. Compare before/after in light and dark at default/minimum window sizes. Verify keyboard-only navigation, VoiceOver labels, settings persistence, per-app isolation, provider status, browser import, and app connection setup. Run the project check and signed launch, attach comparison screenshots to the PR, then hand off one combined build.

Follow 00-NOW and the integration branch workflow. Keep the blueprint and historical specs intact; update the owning architecture files with shipped behavior only after implementation evidence exists. Melon App Pet execution routing remains a separate harness issue.
