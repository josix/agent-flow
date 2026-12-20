# Agent Flow

A Claude Code plugin that carries a task from request to checked change. Specialised agents explore, plan, implement, review and test. A run counts as verified only when the project's own checks passed on the reviewed code, and the report tells you plainly when they didn't or couldn't.

## Install

```
/plugin marketplace add josix/agent-flow
/plugin install agent-flow@josix-plugins
```

You need `git`, `jq` and Bash 3.2 or newer. `/explain` also needs Python 3. To run it from a clone, use `claude --plugin-dir /path/to/agent-flow`. Details: [Installation](docs/getting-started/installation.md).

Coming from 1.14 or earlier? Read [Upgrading](docs/getting-started/installation.md#upgrading-from-114) first. Old `.claude/observability/events.db` files may contain secrets and should be deleted.

## Use

```
/orchestrate Add input validation to the registration form
```

| Command | What it does |
|---|---|
| [`/orchestrate <task>`](docs/guides/using-orchestrate.md) | Makes a change with review and verification, or writes a report for a question |
| [`/deep-dive`](docs/guides/using-deep-dive.md) | Maps the repository. Reuse the result with `/orchestrate --use-deep-dive <task>` |
| [`/agent-flow:explain <topic>`](docs/guides/using-explain.md) | Builds an interactive HTML page about one topic |
| [`/agent-flow:analyze`](docs/guides/using-analyze.md) | Deprecated. Use [AgentsView](docs/guides/using-agentsview.md) |

Options go before the task text. They are listed in the [Commands Reference](docs/reference/commands.md).

## How a run works

1. The orchestrator turns your request into a goal with constraints and assumptions, and chooses a [profile](docs/guides/using-orchestrate.md#profiles) by size and risk.
2. Riko explores and Senku plans. Small tasks skip this.
3. A workflow runs the rest: Loid implements, then Lawliet, a [review panel](docs/guides/using-orchestrate.md#review-panel) and Alphonse review and test in parallel. Findings go back to Loid for a limited number of rounds. When nothing is open, new reviewers read the whole change once more ([fresh re-review](docs/guides/using-orchestrate.md#fresh-re-review)), and the run is complete only after they find nothing new.
4. The orchestrator checks that the reviewed files haven't changed since, and reports.

Only a run in which every configured check passed, with no finding open, ends with `<orchestration-complete>TASK VERIFIED</orchestration-complete>`. If the environment blocks a check or a tool is missing, the run ends as [unverified](docs/concepts/evidence-based-verification.md#when-a-run-is-unverified) instead.

The [agents](docs/reference/agents.md) have separate roles and tools, so nobody approves their own work.

## In every session

Two [hooks](docs/reference/hooks.md) also work outside `/orchestrate`:

- Before Claude finishes a turn that changed code, your tests and type checks run. Failures block the finish.
- Edits to secret files, such as `.env` or private keys, and to system paths are refused.

## Optional additions

| | What it adds | Needs |
|---|---|---|
| [AgentsView](docs/guides/using-agentsview.md) | Search in past sessions | The `agentsview` CLI |
| [Code retrieval](docs/guides/using-retrieval.md) | Search in the code by topic | The [agentic-retrieval](https://github.com/josix/agentic-retrieval) plugin |
| [Codex](docs/guides/using-codex-review.md) | A reviewer from another provider | The `codex` CLI, and `--codex` per run |

Codex is off by default, because it sends your diff and your request to OpenAI. Nothing else in Agent Flow sends code to another provider.

## Documentation

The documentation is at [josix.github.io/agent-flow](https://josix.github.io/agent-flow/) and in [`docs/`](docs/index.md):

- [Your First Orchestration](docs/getting-started/first-orchestration.md): a walkthrough in an empty directory
- [Evidence-Based Verification](docs/concepts/evidence-based-verification.md): what counts as proof, and what is still taken on trust
- [Architecture](docs/architecture/overview.md) and [Design Decisions](docs/architecture/design-decisions.md)
- [CHANGELOG](CHANGELOG.md)

## Contributing

[`.claude/CLAUDE.md`](.claude/CLAUDE.md) describes the layout, the checks and the conventions. Run `bash scripts/validate-plugin.sh` before you commit.

## Acknowledgments

The teaching approach of `/agent-flow:explain` comes from [codebase-to-course](https://github.com/zarazhangrui/codebase-to-course) by [Zara Zhang](https://github.com/zarazhangrui).

## License

MIT
