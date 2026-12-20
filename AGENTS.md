# AGENTS.md

The one instruction file for every coding agent in this repo — Claude Code (via `CLAUDE.md`, which
imports this file) and Codex. Keep it under ~150 lines: the layer rule, build/test/run, the
multi-agent safety rules, and where the docs live. Everything else belongs in `docs/` or a skill.

## Start here

- **The plan:** `docs/master/DORAX-BLUEPRINT.md` — product, architecture, code, docs, workflow,
  the 15-week plan and the owner's decisions. Follow it; do not rewrite it.
- **Now:** `docs/master/00-NOW.md` — the next few tasks in order, and the owner's decisions.
- **Models and context:** `docs/master/00-MODEL-ROUTING.md` — which model & quota pool per job across Claude, Antigravity (`GEMINI.md`), Codex, and Gemini Web (`agx`).
- **The queue:** GitHub Issues, milestone `1.0`. The milestone is the current order of work.
- **How the code is laid out today:** `docs/engineering/codebase.md`.
- **Before naming the next task:** reconcile `docs/master/00-NOW.md`'s In progress, Queued, and Done sections against the current checkout and recent task evidence. Never recommend an issue that is already recorded complete; when they disagree, fix the work-order document in the same task before handing off.
- **Code-backed answers:** Record the checkout branch and commit; check local changes. Use the brain,
  roadmap and graph to find the right path, then verify every important claim in current source
  or tests and cite `path:line`. Separate implemented behavior, what tests cover, what ran, and
  what is only planned. If source cannot be opened, say so instead of giving a code verdict.
- **How work is done:** `docs/master/00-ENGINEERING-OPERATING-MODEL.md`.
- **Architecture truth files:** `docs/architecture/`.
- **Runbooks:** `docs/runbooks/` — ship a release, diagnose an AI turn, the owner's workspace
  (`my-workspace.md`: the main checkout stays on `general-chat-agent`; never edit or switch it).
- **Any account, any session:** when the owner says "continue" or "take over", follow
  `docs/runbooks/coordinate-across-accounts.md` — the repo is the handoff, never the chat.
  On the Mac: `/loop /builder`. In the cloud: `/planner`.

## Swift and macOS skills

Every coding agent uses [the task-based skill map](docs/engineering/swift-agent-workflow.md) for
Swift, SwiftUI, Xcode, and macOS UI work. Open the relevant skill directly when your client does
not discover it. Use the repository scripts and architecture as the source of truth.

## DoraX architecture rule

One Dock, focus-scoped; job separation via participants + intent + lane (owner 2026-10-27, #327).

- Global Context and the frontmost App Pet are ONE surface: the frontmost app is the
  default focus, ⌘ zooms out to Global (cross-app) and back. One state, one running-apps row, one
  input; focus (`SurfaceFocus`, `UI/SurfaceFocus.swift`) is the only difference.
- A single-Pet conversation promotes to Combined Chat only after another Pet is explicitly
  connected. Connection is scope, never permission to write. App Pet and Combined Chat remain
  distinct jobs even though they share the shell and orchestration harness.
- General Chat is Dora's Mac-wide conversation, not the frontmost app's Pet. It may borrow an app
  ability for one turn, but remains General Chat and does not load that Pet's memory. Only explicit
  **Open in App Pet** creates an anchored, remembered app conversation.
- Media Dock and Selection Scope keep their own jobs; Selection is explicit and is not a launcher
  or silent normal-launch takeover; Media Dock is not a chat surface.
- Behaviour is decided per request by query intent + lane (`RequestLane`/`LanePlan`/`LaneCoordinator`:
  data lane = headless read, UI lane = menu click) — never by which scope you are in.

Unified Dock Surface rule: one shell, multiple modes, stable state, mode-specific content. Do not
create separate floating visual containers per mode; use shared shell, input, row, animation, and
size rules.

The Corner (`AppChat*`, `Corner*`, `SelectionScope*`) is the only shell. The old Dock's window and
screen are gone (#257); `Search/DockCore*` is now only the engine behind the Corner's App Chat
and Global results, run windowless by `DockEngine`. Read `docs/master/00-DOCK-AND-CORNER.md` before
touching either.
- Reuse the engine's code; never write a second copy. Move code out of `DockCore*` rather than
  copying it.
- App Pets are profiles/presentations over that one engine. Do not create one model loop, registry,
  conversation store, native service layer or approval path per Pet. Canonical design:
  `docs/superpowers/specs/2026-10-27-app-pets-combined-chat-design.md`.

## Build, run, test

Pure Xcode project — no Makefile, no SPM package at the root.

**After every code edit, build + relaunch with the shared script — never raw `xcodebuild` + `open`:**

```bash
./scripts/dev-run.sh     # builds Debug into main checkout's .build/XcodeDerivedData and relaunches THAT signed app
./scripts/build-debug.sh # build only, same shared DerivedData
./scripts/check.sh       # the gate: Debug build + oversized-file warning; --full adds the tests
./scripts/test.sh        # whole suite (offline: no API key, no network)
./scripts/hand-check.sh  # live General/Global checks; optional explicit running-app scope
./scripts/corner.sh bottom  # hand checks: open the Corner (centre|bottom|global|general|cmd|ask|hide|state)
```

Agents open the Corner with `scripts/corner.sh`, never synthetic ⌘⌘ / ⌥⌥ — those are read from a
global key monitor that synthetic events do not reach. It prints the app's own state (scope,
phase, centred, on screen); DEBUG builds only (`App/DevCornerRemote.swift`).

**Hand-check scope:** use `corner.sh general` (General Chat, no `--app`). Never launch Calculator,
Safari, Terminal, or any other app just to have a neutral scope — it annoys the owner and may leak
private context. If an App Pet scope is needed, use an app that is **already running** and holds
nothing private. If you sent a test message, clean it up with `corner.sh clear` — but **only if
the thread was empty when you opened it**; do not clear an existing owner conversation.

Why: **every agent (Claude Desktop, Claude Code, Codex, Antigravity) and every worktree builds into
one shared `<main-repo>/.build/XcodeDerivedData/Build/Products/Debug/Context-Dock.app`** (symlinked at
`~/Applications/Context-Dock.app`). Never run raw `xcodebuild` into Xcode's hashed DerivedData or copy
per-worktree `.app` bundles — a single signed binary updates in place, saves gigabytes of disk space,
and preserves macOS Accessibility grants across rebuilds. `dev-run.sh` is the single source of truth.

**Before finishing a turn that touched Swift, `./scripts/check.sh` must pass.** Claude's `Stop` hook
runs it automatically.

The suite lives in `Context-DockTests/` and uses **swift-testing** (`import Testing`, `@Test`), not
XCTest. The app's single-instance guard stands down under XCTest (`ILauncherApp.swift`), which is
what lets the test host start while the developer's copy is running. Anything needing a live model
is NOT in this suite — provider behaviour is verified by hand against the running app.

A new worktree fails its first build in `actool` until `Context-Dock/AppIcon.icon` (git-ignored) is
copied in from the main checkout.

Releases: only when the owner says **"ship it"** — see `docs/runbooks/ship-a-release.md`. Agents
never run `ship.sh` on their own.

## Integration branch

**The live integration branch is `general-chat-agent`, not `main`.** Every builder/fix PR bases on `general-chat-agent` (e.g. #276/#295/#297/#299/#301). `main` is a stale release base, ~788 commits behind (tip still PR #8); it only advances when a release PR (`scripts/release-prep.sh`) merges at `ship it`; `scripts/ship.sh` then publishes what `main` says and pushes nothing. So: catch up from `general-chat-agent`'s `docs/master/00-NOW.md`, never main; cut every worktree with `source_branch general-chat-agent`; open PRs with base `general-chat-agent`. A build cut from main shows old UI and produces bug reports for things already fixed.

## Working alongside other agents

2–4 Claude/Codex sessions run against this repo at once. Assume a file you did not touch is being
edited by someone else **right now**, and that HEAD moves under you.

- **One agent = one worktree = one branch = one issue.** Put work in `.claude/worktrees/`, not the
  shared tree.
- **Clean up after a merge.** When your PR merges, remove its worktree (`git worktree remove <path>`;
  it refuses if there are edits) and delete the merged branch. Never remove a worktree with
  uncommitted edits, commits not on `general-chat-agent`, or a running app built from it.
- **Claim before you build.** At the start of a task, list the open PRs (`gh pr list`). If one already
  covers your task, stop and tell the owner. Otherwise branch fresh from `origin/general-chat-agent`
  (never reuse a branch whose PR is merged) and open a **draft PR titled with the task number**
  (`Task 4b: …`) within your first commits. Open PRs are the live list of who is doing what.
- **Never `git add -A` / `git commit -a`.** Stage explicit paths only — anything else sweeps up
  another session's half-finished work.
- **Never** `git checkout -- .`, `git stash`, `git reset --hard`, or branch switches on the shared
  tree. Those destroy uncommitted work you cannot see.
- **Never push to `main`.** Changes reach `main` through a pull request with green CI.
- **Re-check before you conclude.** `git log --oneline -3` and `git status` at the start of a task,
  and again before reporting counts or "this is all the usages" — both change mid-task.
- If `git status` shows modifications you did not make, leave them alone and say so.
- **Design with an Elephant, review with a Goldfish (EGM).** The session/planner holds deep context (Elephant); reviews (specs, PR diffs) belong to zero-context subagents (Goldfish). Never evaluate your own design or code using conversational memory — feed the reviewer subagent only the written document or diff and cited references.
- Cross-session progress goes in `MEMORY.md` at the repo root — append-only, one dated line per
  session.

## Mandatory completion loop

Every agent owns the full task loop. A task is not complete because the code compiles: it is
complete only after the changed workflow is verified, committed, merged, and handed off. Treat the
checkout, running app, tests, PR, worktrees, and queue as production assets you own.

1. Claim exactly one issue and record the branch, starting SHA, and dirty files. If another PR or
   worktree owns it, stop and coordinate instead of overlapping.
2. Implement the smallest complete change. Run focused tests while the app is stopped, then run
   `./scripts/check.sh` (and `--full` when the task requires the full suite).
3. Launch the canonical signed app with `./scripts/dev-run.sh`. Hand-check the real entry point,
   not only a launch smoke test. For UI, check every required placement/theme/reference surface;
   for app integrations, exercise the real installed app or a disposable safe fixture. Record the
   exact observed result, not “looks good.”
4. Review the draft PR/diff with fresh context, fix every in-scope finding, and record an audit
   confirmation in the issue (for example `#545 checked`). Stage explicit paths, commit, push, and
   merge through the PR with green required checks. Never bypass the PR gate by pushing directly to
   `general-chat-agent`; if the repository or tooling forces a bypass, report it as an exception
   and do not call it a normal merge.
5. After merge, pull/verify the merged integration SHA in the main checkout, relaunch the
   canonical app, and repeat the changed workflow. A pre-merge hand-check does not replace this.
6. Update the brain issue and status/work-order docs with: tested SHA, tests, hand-check result,
   PR/merge result, remaining gaps, and the next issue. Then provide the next-task paste block.

Stop only for a real failure, safety concern, or product decision requiring the owner. If stopped,
leave an issue comment with what ran, the exact blocker, current SHA/worktree, and the resume point.

After the merge, perform a functional hand-check against the canonical merged app; a launch-only
smoke test is not enough. Exercise the changed workflow and record the observed result. Fix every
in-scope finding in the same task; if a finding is out of scope or blocked, document the concrete
reason in the relevant repo doc and handoff. After the hand-check, update the relevant
status/work-order doc and `docs/master/00-NOW.md` with the result and next queue position,
finish any required commit/push in the current session, and end with the next-task paste block
for a fresh session.

### Closeout evidence and cleanup

The final handoff must state: issue and PR link, merged commit SHA, branch, focused/full test
commands and counts, `check.sh` result, live hand-check commands and observed results, screenshot
locations for UI work, `git status`, and the next task. Include one short “Skipped / risk” line;
never hide an unverified path behind a green build. Every task still hand-checks the running
canonical app when it can run; docs-only and test-only tasks should state that no changed workflow
was applicable, but must not silently skip the live-app sanity check.

After merge, inspect `git worktree list --porcelain` and running Context-Dock processes. Remove only
worktrees whose branch is merged, whose status is clean, whose commits are reachable from
`general-chat-agent`, and which are not building or running the canonical app. Use
`git worktree remove <path>` and delete only the merged local branch. Never delete a dirty,
unmerged, active, or another agent's worktree; report it and leave it in place. Do not delete
`.build`, shared DerivedData, app state, receipts, or owner conversations to save space.

**Standing owner rule (2026-12-20):** On every task, once the hand-check is verified and checks are
green, commit, merge the PR into `general-chat-agent`, remove the clean merged worktree immediately
to save disk space, and **always** end the final message with a ready-to-paste prompt block for the
next task from `docs/master/00-NOW.md`.

## Finish the started task before taking the next one

Work is sequenced deliberately, and the sequence is the owner's.

When a task is underway and the owner asks for something else, **finish the current task first**,
then take the new one. Say plainly that the new item is queued and where it sits; do not silently
drop it, and do not abandon half-built work to chase it. The exception is the owner saying to
switch, or the new item making the current task pointless. A defect found *inside* the current task
is part of it and gets fixed on the spot.

When the plan is a numbered sequence, name the task being worked on and what comes next.

**Every finished task ends with a hand-off, unasked.** The last message of a task that opens or
updates a PR must say, in this order: the PR link; what the owner should try by hand before
merging (a short checklist); and the next task from `docs/master/00-NOW.md` with its paste block.
Never end on an open question the plan already answers — if `00-NOW.md` names the next task, say it.

**Every code fix ends with "what to check", unasked** (owner 2026-10-06: "after code fix always say
what i need to check"). Not only at the end of a task: any message reporting a code change — a fix,
a rebase, a CI repair, a review follow-up — closes with a short checklist of what the owner should
try in the running app to confirm it, one line per change: where to go, what to do, what they should
see. If nothing in the change is visible by hand (a test-only or docs-only change), say so in one line.
The checklist comes with the terminal command to update and launch the single canonical signed app
in place (`cd ~/Developer/Context-Dock && ./scripts/main.sh` when pushed to `general-chat-agent`, or
`./scripts/dev-run.sh` inside the active worktree — never spin up duplicate per-worktree `.build` copies).

**UI work is checked by eye, not only by tests.** Any change a user can see is not done until the
agent has launched the app (`./scripts/dev-run.sh`), taken screenshots of the changed surface **and of
its reference** — Global Context for other Corner scopes, the neighbouring board for a board — and compared
them: shell width and height, padding, field size, pill and icon size, strip style, alignment, nothing
clipped or truncated. Differences are fixed or listed in the PR; the screenshots go in the PR.

## Project brain (llmbrain)

Cross-session memory — owner decisions, issues, docs and past sessions — lives in the llmbrain
brain, not in chat history. It is the cheapest way to get oriented.

- Before planning, or answering "what was decided / where are we", search the brain first: the
  llmbrain MCP tools, or `llmbrain search "<topic>"` and `llmbrain get <link>`.
- Lookup order: brain (decisions, status) → `docs/master/00-NOW.md` (the work order) → graphify
  (code structure) → raw source, reading only the line ranges you need.
- A new owner decision is recorded in the brain and in `00-NOW.md` the same day.

## Codebase navigation

Before grepping or reading raw source, ask the knowledge graph:

- `graphify query "<question>"` when `graphify-out/graph.json` exists; `graphify path "<A>" "<B>"`
  for relationships; `graphify explain "<concept>"` for one concept.
- `graphify-out/wiki/index.md` for broad navigation; `graphify-out/GRAPH_REPORT.md` only for broad
  architecture review.
- Dirty `graphify-out/` files after hooks are expected, not a reason to skip it.
- After modifying code, run `graphify update .` (AST-only, no API cost).
- **A worktree has no graph of its own** (`graphify-out/` is gitignored, one per checkout). Query
  the main checkout's graph instead — same flag for `path` / `explain`:
  `graphify query "<q>" --graph "$(git worktree list | head -1 | awk '{print $1}')/graphify-out/graph.json"`.
  A missing local graph is never a reason to fall back to grepping.
- The main checkout's graph refreshes through git hooks (`graphify hook install`: post-commit and
  post-checkout, plus a local post-merge hook for pulls). If its `graph.json` is more than a few days
  old, run `graphify update .` in the main checkout. OpenCode gets the graph reminder from
  `.opencode/plugins/graphify.js`.

Large files — read only the range you need: `Search/DockCore.swift` (1,602 lines),
`Search/DockCore+ContextualActions.swift`.

## Diagnosing an AI turn

OSLog notice-level logs are not persisted on the development Mac. Use the app's turn log —
`docs/runbooks/diagnose-an-ai-turn.md`.
