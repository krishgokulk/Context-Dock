# #50 custom-list row verification · 22 December 2026

Base `general-chat-agent` at `da93c374dcd7467e37220ed2aa5f305b15bcf101`. Scope is newly migrated `provider:custom` commands. Existing installations were left alone.

## Finding and fix

The migration wrote singular `action`, which `PluginRowModel.make` ignored. A static `open.value` would also have overridden the selected item. The open schema requires a static value or app. The new `openRowPath` action accepts a user row request, shares the legacy existing-path check (ID before icon, tilde expanded), and uses a file URL. Authored actions get the selected script ID and title, including the one-based missing-ID fallback. The legacy custom-list runner ignores URL, file and AI undo types, so these do not enable fallback or a shell action.

## Local evidence

- Xcode reported no account or provisioning profiles. `CODE_SIGNING_ALLOWED=NO ./scripts/check.sh` passed, with the existing oversized DockCore file warning. No signing or permission settings changed.
- Used a temporary copy of `scripts/test.sh` changing only its test DerivedData directory. With `CODE_SIGNING_ALLOWED=NO`, 28 migration, 10 node props, 8 registry, 13 runtime and 24 schema tests passed. One temporary fixture export test also passed. Total 84 passed, 0 failed, 0 skipped. Local result at `/tmp/dorax50rows.mWQDhR/focused.xcresult`. The full suite was not run.
- `CODE_SIGNING_ALLOWED=NO ./scripts/dev-run.sh` launched canonical Debug PID 56006 at 14:06:35 GMT. Binary SHA-256 `a035d43878a0f7b3ef297d3369ae3637a3331830c8871c59e610477dbb353d0e`. Both manifests came from PluginMigration and appeared enabled after startup in Settings → Packs → Installed.
- Open as Window displayed A50 and B50 in both panels. Clicking B50 in ZqfiftyPaths (opaque ID, icon path) opened Finder at `/private/tmp/dorax50rows.mWQDhR/B50`. Finder’s Window menu listed B50 and no A50. Closed B50. Clicking B50 in ZqfiftyScript wrote exactly `opaque|B50` and no fixture folder appeared.
- `scripts/corner.sh general` reported mode general, onScreen true. No message sent or conversation cleared. Global Search did not surface the fixture by name in this check. The native verification used Settings, and does not establish inline search or keyboard parity.
- Removed the disposable pack, rows, receipt, export test and temporary build data. No existing plugin was edited.
- Restored canonical integration Debug from `da93c374` at 14:12:12 GMT, PID 57131. First General request during startup timed out. Retry reported general on screen, then hide restored general off screen.

## Global Search follow-up · tested code 1fa3a68ebff55588a4664f21ecfe00064317e688

The fixture qualified for indexing. Startup seeds Essentials and warms the registry (`App/ILauncherApp.swift:276–279`). Both generated manifests were enabled in Installed. The first Open as Window command orders a new panel forward without making it key. Repeating that command brought the same panel into focus (`UI/Plugins/PluginWindow.swift:17–22,54`). Both panels rendered A50 and B50. This proves successful startup and panel access, but does not measure first-render latency.

The absence is consistent with an existing Global Search conversion defect. The following paths are relative to `Context-Dock/` and unchanged from `da93c374`.

1. `Services/GlobalSearchIndexBuilder.swift:407–414` enumerates all enabled, valid plugins. `Services/GlobalSearchService.swift:780–805` uses the manifest name and emits a plugin action. There is no pin, keyword, or scope prerequisite here. The live in-memory index was not instrumented.
2. `Search/DockCore+GlobalContextActions.swift:191–199,1249–1261,2186–2200,2437–2452` converts indexed documents into the live result list. The plugin switch branch only assigns the icon. It never appends a result. The search for ZqfiftyPaths returned 35 rows, including unrelated menu commands. Native Down expanded the menu list. The fixture was absent, so Return was withheld.
3. `UI/AppChatMenuBrowsing.swift:179–195` prefers nonempty live results over the direct document fallback. The later named-app supplement only admits cached menus (`UI/GlobalQuery.swift:258–266`). An actual plugin document could open inline via `UI/AppChatMenuBrowsing.swift:2571–2575`. The alternative strip route requires a saved Dock pin (`UI/Plugins/PluginStripTile.swift:218–228`). No user pin or global setting was changed.
4. Inline B and keyboard activation remain unverified. The row renderer uses a tap gesture (`UI/Plugins/Components/PluginPanelViews.swift:137–139`). Enter runs a focused prompt row (`UI/AppChatMenuBrowsing.swift:2454–2468`), and entering a plugin scope clears prompt rows (1246–1256). Do not assume those keys select a plugin row.

Separate follow-up outside #50: test the conversion with an enabled panel plugin and competing menu hits, preserve the plugin document identity through the result list, then verify inline click and keyboard routing with two inert rows. No search or keyboard code changed here.

## Local follow-up · Global Search and keyboard acceptance

Tested code `34bd36cc8aeed4d5910ec89095283777d6a6bf31` on `fix/50-global-plugin-routing`, stacked on the unchanged draft #567 head `462e9d885e93873b84c529a655aef11dc49c2003`. The findings below supersede the inline verification gap above for this local branch only.

- Before the converter fix, `CornerPluginBoardTests.indexedPluginRouting` expected one result and received zero. The live converter now keeps the document ID and uses the existing panel or one-shot route. Missing, disabled, invalid and app-bound fixtures were excluded. An ordinary app result retained its ID alongside the plugin.
- With conversion alone, Qzkscript appeared first and opened inline, but two Down presses did not select a row. The inline panel now owns selection for a root list when the prompt is empty. Return requires an explicit choice. Changing the rows, typing or leaving scope clears selection.
- Final unsigned Debug run on 22 December 2026, PID 69497, 16:13:58 GMT. Executable SHA-256 `ec6505336b3af867ec25a95ffad6e21987dd054cb21cd84356214223f4e6dad9`. Both fixtures were generated by PluginMigration from disposable custom commands. No pin or settings change was required.
- Used `scripts/corner.sh global`, `type` and `down`. Each exact fixture was first among 17 results. Clicked its result to enter the inline board. With the field focused, native Down selected A50, then Down selected B50 alone, confirmed by accessibility on both panels. In Qzkscript two Returns appended only one line, `opaque|B50`. In Qzkpaths Return opened Finder at `/private/tmp/dorax50global.7DBRE3/B50` via the icon fallback. Finder’s Window menu listed B50 and no A50. Closed B50. Back returned to Global Search. The ordinary Finder query ranked Finder first of 31 without activation. General Chat opened without sending a message.
- `CODE_SIGNING_ALLOWED=NO ./scripts/check.sh` passed with existing oversized-file warnings. A temporary copy of `scripts/test.sh` used fresh test DerivedData. All 45 final tests passed, zero skipped (6 CornerPluginBoard, 28 PluginMigration, 8 PluginRegistry, 3 BrowserHistoryMenuRows). Local result `/tmp/dorax50global.7DBRE3/focused.xcresult`. No full suite or signed build on the stacked branch.
- After two build database I/O failures, moved only idle canonical build.db files to `/tmp/dorax50global.7DBRE3/db-backup` and let Xcode regenerate them. Removed the fixture pack, folders, scripts, receipt and temporary test build. Restored the original checkout’s canonical app at `da93c374`, PID 70384, 16:18:19 GMT. General Chat showed and hid. Remote integration advanced to `2c9315bf92d9e8533c51791e584314f300cd516b` during verification through #566, changing only the work-order document.
