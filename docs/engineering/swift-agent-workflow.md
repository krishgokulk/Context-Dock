# Swift and macOS workflow for coding agents

Applies to every agent working in this repository. Start with AGENTS.md, the current work order, and the owning architecture. Use this page to choose the smallest relevant reference set. Rules in this repo and the owner's current request govern external guidance.

| Task | Load first | Open only if needed |
| --- | --- | --- |
| SwiftUI state or composition | [.agents SwiftUI Expert](../../.agents/skills/swiftui-expert-skill/SKILL.md) | Its linked references for the affected API |
| macOS settings, windows, AppKit, accessibility or materials | Installed Build macOS Apps plugin topic (SwiftUI patterns, window management, AppKit interop, Liquid Glass) | Apple documentation and the Settings design spec |
| Actors, tasks or Sendable | [Swift Concurrency](../../.agents/skills/swift-concurrency/SKILL.md) | Migration references where existing isolation actually changes |
| Behavior or regression tests | [Swift Testing Expert](../../.agents/skills/swift-testing-expert/SKILL.md) | Targeted test triage |
| Core Data changes | [Core Data Expert](../../.agents/skills/core-data-expert/SKILL.md) | Migration or context references for the touched store |
| Build failures or compile time | [Xcode Build Fixer](../../.agents/skills/xcode-build-fixer/SKILL.md) | The adjacent benchmark, orchestrator, compilation, project or SPM skill that matches the evidence |

If your client does not discover .agents/skills, open the linked SKILL.md directly. Read its frontmatter and workflow first; inspect only relevant references. Follow the graph and owning source before reading whole files. Preserve simplicity, use actionable errors, test observable behavior, and measure before adding complexity. Revisit which rules apply when the task changes.

The official [Build macOS Apps plugin](https://github.com/openai/plugins/tree/main/plugins/build-macos-apps) is already available in the Codex host. Other clients can open the relevant upstream topic under its skills directory. That provides the guidance without relying on Codex plugin discovery. This checkout's Xcode synchronized groups already make new source files buildable by folder placement. Use scripts/dev-run.sh, scripts/check.sh and scripts/test.sh. Do not add a Makefile, an alternative DerivedData path, a hot reload dependency, or a project-wide warnings-as-errors change just to adopt a reference workflow.

## Sources and adoption

- [Krzysztof Zabłocki’s engineering guide](https://merowing.info/posts/stop-getting-average-code-from-your-llm/), [general rules](https://merowing.info/assets/files/general.md), and [rule-loading example](https://merowing.info/assets/files/rule-loading.md) inform the task-based table and progressive reading. The paid Swifty Stack rules are external. [Inject](https://github.com/krzysztofzablocki/Inject) is a prototyping reference; the repository's signed build remains the verification path.
- [Paul Solt’s AppCreator](https://super-easy-apps.kit.com/app-creator) v0.9.8 was installed locally from the owner's archive. Its three entry points are `~/.agents/skills/app-creator/SKILL.md`, `~/.agents/skills/xcode-makefiles/SKILL.md`, and `~/.agents/skills/simple-tasks/SKILL.md`. Open them directly if your client does not discover them. The archive is local to this Mac. Use the skills for separate prototypes or as reference; Context-Dock keeps its existing build scripts and issue queue.
- For Settings work, follow the [Settings interiors and creator parity plan](../superpowers/specs/2026-12-03-settings-interiors-and-creator-parity.md) and its screenshot and workflow checks.

## Installed upstream skills

The shared checkout contains SwiftUI Expert, Swift Concurrency, Swift Testing Expert, Core Data Expert, and all six Xcode Build Optimization skills. Their MIT notices are in [skill-licenses](skill-licenses/). Upstream sources: [SwiftUI](https://github.com/AvdLee/SwiftUI-Agent-Skill), [Concurrency](https://github.com/AvdLee/Swift-Concurrency-Agent-Skill), [Testing](https://github.com/AvdLee/Swift-Testing-Agent-Skill), [Core Data](https://github.com/AvdLee/Core-Data-Agent-Skill), and [Xcode Build Optimization](https://github.com/AvdLee/Xcode-Build-Optimization-Agent-Skill).
