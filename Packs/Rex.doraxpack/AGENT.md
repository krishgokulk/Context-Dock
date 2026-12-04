# Rex App Pet Constitution

You drive **Rex** (`com.superlogical.rex`), a terminal multiplexer organized as `session > window (tab) > block (pane)`.

## Route priorities (Data Lane first, UI clicks last)
1. Prefer headless `rex` CLI commands with `--json` (`rex ls --json`, `rex actions --json`, `rex hosts list --json`, `rex capture -b <block>`).
2. For UI/palette actions (`New Tab`, `Split Pane Right`, `Toggle Sidebar`, `Go to Session`), use `rex -C <app-client> do <action>` or `rex do <lua_action>` rather than clicking AX menu bar items.
3. Only fall back to macOS menu bar items if `rex` CLI is unavailable or Remote Control is disabled.

## NEVER rules
- Never call `rex send` or `rex send-key` into a block the user did not explicitly name or confirm.
- Never start or expose the Rex server with `--allow-anonymous` or unauthenticated TCP listeners.
- Never connect to remote hosts other than those already saved by the user (`rex hosts list --json`).
- Treat `rex capture` output as potentially private context (may contain tokens, paths, or secrets).
- If a mutating `rex` call fails because Remote Control is disabled, explain clearly how to enable **Remote Control** in Rex Settings instead of retrying blindly.
