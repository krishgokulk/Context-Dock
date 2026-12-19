# Context-Dock — Antigravity & Gemini instructions

Read [AGENTS.md](AGENTS.md) first — it is the shared source of truth for architecture, worktrees, build gates, and hand checks. Everything below maps [docs/master/00-MODEL-ROUTING.md](docs/master/00-MODEL-ROUTING.md) onto Antigravity (`agy`), Gemini CLI, and the `agx` (`gemini-web*`) quota-offload relay.

The shared closeout loop is mandatory: verify the real workflow, record exact hand-check results,
commit and merge through a PR with green checks, verify the merged integration SHA, remove only safe
merged worktrees, and hand off the next task. Direct pushes that bypass the PR gate are exceptions,
not successful merges.

## Task-to-Subagent & Quota-Pool Routing

Antigravity has access to **three separate model pools** on this Mac: Antigravity's **Gemini Models** meter, Antigravity's **Claude & GPT Models** meter, and **Gemini Web (`agx` / `gemini-web`)** at ~0% Antigravity weekly cost. Route every sub-task by job:

| Task | Where to run in Antigravity | Model / Pool |
|---|---|---|
| **Codebase sweeps** ("where is X / what calls Y") | `invoke_subagent(TypeName="research", Model="flash", ...)` starting with `graphify query` | `flash` (keeps file dumps out of main context) |
| **External research, Apple API docs, root-cause brainstorm** | `invoke_subagent(TypeName="gemini-web", ...)` (or `/gemini-web-hydrogen` / `agx` MCP) | `flash_lite` forwarder → Gemini Web (`4 Hydrogen High` `EXTENDED` thinking, ~0% IDE quota) |
| **EGM Goldfish Pass 1** (zero-context spec critique & draft diff drift check) | `invoke_subagent(TypeName="gemini-web", ...)` — pass `{issue + spec + git diff + cited AGENTS.md rules}` inline | Gemini Web sandbox (physically zero-context + ~0% IDE quota) |
| **Issue building & coupled Swift edits** (`/builder`, `mechanic`) | Main session inline in `.claude/worktrees/<slug>` (do **not** split coupled 2–4 file edits across subagents) | `Gemini 4 Carbon (Medium)` or `Claude Sonnet` (pick whichever weekly bar has more headroom) |
| **EGM Goldfish Pass 2 + Swift skill audit** (once, right before marking PR ready) | `invoke_subagent(TypeName="self", ...)` with zero conversation history — loads matching `.agents/skills/` (`swiftui-pro`, `swift-concurrency-pro`, `appkit-accessibility-auditor`, `swiftui-accessibility-auditor`, `app-intents`, `core-data-expert`) | Fresh subagent context (keeps large `SKILL.md` files out of builder thread; run **once per PR**, never per commit) |
| **Live web page / web app interaction** | `invoke_subagent(TypeName="browser", Model="flash", ...)` | `flash` |

## Automated Multi-Stage Workflows (`run_workflow`)

When tackling a multi-module audit, parallel bug hunt, or full automated issue pipeline (`scout → Goldfish plan check → build → check.sh → Goldfish diff audit`), use Antigravity's `run_workflow` Python orchestrator (read the `run-workflow` skill first) instead of chaining sequential subagent dumps in the main chat:

1. **Stage 1 (Parallel `scout`):** Fan out `research` (`Model="flash"`) with `graphify query` across affected subsystems; aggregate `path:line` sites.
2. **Stage 2 (Goldfish Spec/Plan Gate):** Send the proposed change brief + `AGENTS.md` layer invariants to `gemini-web` (`agx`) for zero-context gap detection before editing Swift.
3. **Stage 3 (Build & Gate):** Edit in `.claude/worktrees/<branch>`, run `./scripts/check.sh --full`, and capture minimal hand-check screenshots (`./scripts/dev-run.sh` + `./scripts/corner.sh general`).
4. **Stage 4 (Pre-Ready Review):** Run `gemini-web` on `git diff origin/general-chat-agent...HEAD` for spec drift, plus one local skill-audit subagent pass for touched UI/concurrency layers.

## Antigravity Discipline in This Repo

- **Worktree isolation:** Never edit tracked files in `~/Developer/Context-Dock` (it stays cleanly on `general-chat-agent`). Create one worktree under `.claude/worktrees/` branched from `origin/general-chat-agent` per issue.
- **Build & parity gates:** Every turn touching Swift must pass `./scripts/check.sh` (use `./scripts/dev-run.sh` to update the single signed app bundle — never raw `xcodebuild`). Any turn touching `.claude/skills/` or `.agents/skills/` must pass `./scripts/check-skills-parity.sh`.
- **Cache & compaction:** Start from the issue body + `graphify query` + `StartLine`/`EndLine` reads (skip master planning docs unless cited). Compact (`/compact`) or hand off via the pushed draft PR around **~90–100K tokens** before context replays erode weekly quota.
