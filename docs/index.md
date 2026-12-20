# Agent Flow Documentation

Agent Flow is a Claude Code plugin that carries a task from request to checked change. Specialised agents explore, plan, implement, review and test, and a run counts as verified only when the project's own checks passed on the reviewed code.

```
/plugin marketplace add josix/agent-flow
/plugin install agent-flow@josix-plugins
```

```
/orchestrate Add input validation to the registration form
```

## Why

A model can say "all tests pass" without having run them. Agent Flow doesn't accept the sentence. It asks for the command, its exit code and the directory it ran in, lets agents that didn't write the code review it, and tells you plainly when something couldn't be checked. [More about this](concepts/subagents-lie.md).

## What you get

| | |
|---|---|
| [`/orchestrate`](guides/using-orchestrate.md) | A change with review and verification. Effort follows the size and risk of the task |
| [`/deep-dive`](guides/using-deep-dive.md) | A map of the repository that later runs can reuse |
| [`/explain`](guides/using-explain.md) | An interactive page about one topic of your code |
| [Evidence gate](concepts/evidence-based-verification.md) | "Verified" needs a passing command in the right place on the reviewed files |
| [Review panel](guides/using-orchestrate.md#review-panel) | Up to four review angles that vote on each other's findings |
| [Hooks](reference/hooks.md) | Tests before Claude finishes, and no edits to secret files, in every session |

Optional: [session history](guides/using-agentsview.md), [code retrieval](guides/using-retrieval.md), and [Codex](guides/using-codex-review.md) as a second model. Codex is off unless you enable it, because it sends your code to another provider.

## Where to start

- New here: [Installation](getting-started/installation.md), then [Your First Orchestration](getting-started/first-orchestration.md)
- Coming from 1.14 or earlier: [Upgrading](getting-started/installation.md#upgrading-from-114)
- Looking something up: [Commands](reference/commands.md), [Agents](reference/agents.md), [State Files](reference/state-files.md)
- Changing the plugin: [Architecture](architecture/overview.md), [Adding Agents](guides/adding-agents.md), [Adding Skills](guides/adding-skills.md)

Problems and ideas: [GitHub Issues](https://github.com/josix/agent-flow/issues).

---

**Version**: 1.14.0
**License**: MIT
