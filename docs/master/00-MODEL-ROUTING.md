# 00 — Model routing, multi-pool quota economy, and context diet

Work in this repository spans **four independent quota pools**:

1. **Gemini Web (`agx` / `gemini-web`)** — separate Google Gemini Web pool (`4 Hydrogen High` `EXTENDED` thinking + Python sandbox on Google AI Pro `/app`; `4 Carbon` on Ultra `/agent`). Costs **0%** of Antigravity, Claude, or Codex IDE quotas.
2. **Antigravity (`Gemini Models` + `Claude & GPT Models`)** — two separate weekly/5-hour meters inside Antigravity IDE/CLI, plus lightweight `flash` / `flash_lite` subagents and `run_workflow`.
3. **Claude Code (`Opus` / `Sonnet` / `Haiku`)** — `.claude/settings.json` pins `"model": "sonnet"` by default so `/loop /builder` never accidentally burns Opus (~5× token cost).
4. **Codex (`gpt-5.4` / `codex` / `mini`)** — `.codex/agents/*.toml` + MCP servers, acting as a parallel or failover builder/reviewer pool.

Because **the repo is the handoff** (GitHub Issues + isolated worktree + pushed draft PR + `00-NOW.md`), any harness can pick up the next phase or take over mid-issue when another pool's 5-hour or weekly meter runs low.

---

## Which model and pool for which job

| Job | Role | Claude Code | Antigravity | Codex | Gemini Web Offload (`agx`) |
|---|---|---|---|---|---|
| Plan, brainstorm, draft specs | **Planner (The Elephant)** | `opus` (opt-in `/model opus`) | `4 Carbon` (High) or `Claude Opus`, co-piloted with `/gemini-web-neon` | `gpt-5.4` (`high`) | **`agx` (`4 Neon Pro`, `max`)** for trade-off & architecture exploration |
| Build an issue end to end (`/builder`) | **`issue-builder`** | `sonnet` (pinned default) | `4 Carbon` (Medium) or `Claude Sonnet` (pick pool with more weekly headroom) | Default coding model (`medium` effort) | — (keep local tool loop in one model) |
| "Where is X / what calls Y" sweeps | **`scout`** | `scout` (`haiku`) | `research` (`Model: "flash"`) | `scout` (fast/mini tier) | — (local `graphify query` + targeted reads) |
| Mechanical 1–3 file edits, renames, test scaffolding | **`mechanic`** | `mechanic` (`sonnet`) | Main thread or `self` (`medium`/`low` effort) | `mechanic` (`medium`/`low` effort) | — |
| External docs, API research, root-cause second opinion | **Researcher** | `gemini-web` subagent / `agx` MCP | **`gemini-web`** (`flash_lite` relay → Gemini Web) | `agx` MCP (`agx_task_start` / `agx_relay_chat`) | **Primary (`0%` IDE quota)** |
| Zero-context spec & PR drift audit (**EGM Pass 1**) | **The Goldfish (Sandbox)** | `gemini-web` subagent with spec/diff | **`gemini-web`** with inline `{issue + spec + git diff}` | `agx` MCP with `{issue + spec + git diff}` | **Primary (`0%` IDE quota + physical zero-context)** |
| Pre-ready repo + Swift skill review (**EGM Pass 2**) | **`reviewer` / `goldfish-reviewer`** | `reviewer` (`opus`, once per PR) | Zero-context `self`/`research` subagent (once per PR) | `reviewer` (`high`, once per PR) | — (needs local `.agents/skills/` & repo reads) |

Downgrade effort (`medium` → `low`) when the brief fits in three lines and is verified by tests. Upgrade effort (`medium` → `high`) only when a task requires an architectural design choice or root-cause diagnosis after a failed test.

---

## Why `agx` (`gemini-web-neon`) carries Research and Goldfish Pass 1

Under the **Elephant-Goldfish Model (EGM)** (`docs/master/00-ENGINEERING-OPERATING-MODEL.md` §2.1), a Goldfish reviewer must have **zero conversational memory** (*"If it is not written in the spec or diff, it does not exist"*).

- In-IDE `Opus` / `4 Carbon` review passes are the single biggest drain on 5-hour and weekly quotas.
- `agx` (`gemini-web-neon`, powered by a ~2K-token `flash_lite` forwarder in Antigravity or `agx mcp-serve` in Claude/Codex) runs inside the isolated Gemini Web `4 Neon Pro` (`effort=max`) sandbox:
  1. **Physically zero-context:** It cannot see uncommitted local assumptions or chat history — only the written spec, issue body, `git diff`, and cited `AGENTS.md` invariants you pass it.
  2. **Zero IDE quota burn:** Iterative EGM spec-critique loops and early diff sanity checks cost **0%** of Antigravity, Claude, or Codex meters.
  3. **Two-stage review gate:** Use `agx` (`gemini-web-neon`) during spec loops and draft-PR drift checks; run the local repo-aware `reviewer` + Swift skill pass (`swiftui-pro`, `swift-concurrency-pro`, `appkit-accessibility-auditor`) **once**, right before marking the PR ready.

---

## Cost & delegation discipline (how not to blow 5-hour or weekly limits)

1. **Default to mid-tier + `medium` effort for building.** Never leave a build session on `Opus` or `max`/`xhigh` effort. Run tests at default effort; escalate effort only on the specific failure.
2. **Do not over-delegate a single dependent edit chain.** One capable model at `medium` effort editing 2–4 coupled Swift files inline beats an orchestrator spawning subagents per file (lower latency, higher accuracy, no duplicated context). Reserve delegation for:
   - **Parallel / high-volume read sweeps** (`scout` on `haiku` / `flash`) so raw grep dumps stay out of main context.
   - **Overflow quota offload** (`gemini-web-neon` / `agx` for research, spec critique, and second opinions).
   - **Zero-context Goldfish verification** (where fresh memory is mandatory).
3. **One local `reviewer` pass per PR, never per commit.** Keep required skill-review passes inside that single pre-ready review subagent so large `SKILL.md` files never bloat the builder thread.
4. **Switch quota pools proactively below ~20% headroom.**
   - Inside Antigravity: switch the main builder between the **Gemini Models** pool and **Claude & GPT Models** pool depending on which weekly bar has more headroom, while keeping `/gemini-web-neon` (`agx`) active for planning/research.
   - Across clients: if Antigravity or Claude hits a 5-hour cap mid-issue, push the branch and continue from the open draft PR in Codex (or vice versa) via `docs/runbooks/coordinate-across-accounts.md`.

---

## Context diet (protecting prompt cache — lever #1)

- **Compact or hand off at ~90–100K tokens** (before hitting 150K+ uncached refills). Prefer one session per issue; close it once its PR is ready/merged.
- **Query the graph first:** `graphify query "<question>"` before grep; read only targeted `StartLine`–`EndLine` ranges on large files (`DockCore.swift`, `DockCore+ContextualActions.swift`), and never re-read files already in context.
- **Keep MCP surface lean:** Claude connectors stay off (`ENABLE_CLAUDEAI_MCP_SERVERS=false` in `.claude/settings.json` and `.codex/config.toml`). Keep only active project/offload servers (`context-dock` / `dorax`, `llmbrain`, `agx`, `XcodeBuildMCP`).
- **`MEMORY.md` rolling window:** Keep the last ~30 days; once a month the planner archives older dated lines to `docs/history/MEMORY-YYYY-MM.md`.

---

## One source of truth across all harnesses

- `AGENTS.md` is the neutral core every model reads.
- `CLAUDE.md` (`.claude/`), `GEMINI.md` (`~/.gemini/`), and `.codex/` carry harness-specific mechanics (hooks, subagent invocation names, MCP wiring, workflow runners).
- Shared skills that exist in both `.claude/skills/` and `.agents/skills/` must stay identical (`./scripts/check-skills-parity.sh`, enforced by the Stop hook). Platform-specific skills (such as `graphify`) stay in their native harness directory only.
- A local Ollama model gets `AGENTS.md` plus `graphify` output and narrow, reviewed tasks only.

## App Pets provider rule (2026-10-27, #327)

- The provider selected for a conversation remains its default across App Pet and Combined Chat.
- Adding a Pet or step never silently changes providers.
- The host fits recent turns, rolling summary, relevant retrieved history, Pet profile and required
  evidence to that provider's budget; the full local transcript is the source of truth.
- The host owns tool/round/time/no-progress budgets, scope, approvals, execution and verification.
- A provider without tool schemas uses the same typed capability layer through its supported
  bridge; it receives no extra authority.
