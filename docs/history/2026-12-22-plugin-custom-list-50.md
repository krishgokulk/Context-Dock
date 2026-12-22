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
