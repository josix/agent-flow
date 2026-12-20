# Installation

## Requirements

| | Needed for |
|---|---|
| Claude Code, a current version | Everything. `/orchestrate` uses plugin workflows, which are off by default on the Pro plan (turn on **Dynamic workflows** in `/config`); without them it runs a [reduced review](../guides/using-orchestrate.md#without-the-workflow) |
| Bash 3.2 or newer, `git`, `jq` | Scripts and hooks. The Bash that ships with macOS works; on Windows use WSL |
| Python 3.9 or newer | `/explain`, `/analyze` and the Codex helper |

Optional:

| | Adds |
|---|---|
| [`agentsview`](../guides/using-agentsview.md) CLI | Search in past sessions |
| [agentic-retrieval](../guides/using-retrieval.md) plugin | Search in the code by topic |
| [`codex`](../guides/using-codex-review.md) CLI | A reviewer from another provider, only when you opt in |

## Install

### From the marketplace

```
/plugin marketplace add josix/agent-flow
/plugin install agent-flow@josix-plugins
```

### From a clone

```bash
git clone https://github.com/josix/agent-flow.git ~/agent-flow
claude --plugin-dir ~/agent-flow
```

`--plugin-dir` applies to that session only. A Git submodule works in the same way.

## Check the installation

Type `/` in Claude Code and look for `/agent-flow:orchestrate`, `/agent-flow:deep-dive` and `/agent-flow:explain`.

In a clone, you can also run the validator. It checks the plugin's structure and runs its test suites:

```bash
bash scripts/validate-plugin.sh
```

It ends with `✓ All checks passed`, or names what failed or was skipped. `--static` leaves out the test suites.

## What it changes in your project

- It writes [state files](../reference/state-files.md) to `.claude/` and adds a block to `.gitignore` so that Git ignores them. Set `AGENT_FLOW_NO_GITIGNORE=1` to prevent that edit.
- Its [hooks](../reference/hooks.md) apply to every session in which the plugin is active. The Stop hook runs your tests after code changes. To turn it off for a project, create `.claude/skip-test-verification` with a reason in the first line.

Other settings are [environment variables](../reference/commands.md#environment-variables).

## Upgrading from 1.14 or earlier { #upgrading-from-114 }

**Delete old event databases.** Up to 1.14 the plugin recorded tool calls in `.claude/observability/events.db`, and these files can contain secrets. See [how to find and remove them](../guides/using-analyze.md#old-databases-may-contain-secrets).

**Fewer runs end as verified.** An environment that blocks a check, a missing tool, and failures that existed before the change used to be caveats. They now end the run as [`unverified`](../concepts/evidence-based-verification.md#when-a-run-is-unverified). If your scripts look for the completion marker, they will find it less often.

**Removed:**

| Removed | Instead |
|---|---|
| `/team-orchestrate` | `/orchestrate` |
| graphify server, skill and graph steps | [agentic-retrieval](../guides/using-retrieval.md), optional. You can delete `graphify-out/` if nothing else uses it |
| Personal knowledge base, `AGENT_FLOW_PERSONAL_KB_PATH` | Nothing. Your own MCP server and notes aren't touched, but the agents no longer use them. Remove the variable |
| Live logging hooks | [AgentsView](../guides/using-agentsview.md) |
| `--max-iterations` | Nothing; it had no effect. The profile sets the number of rounds |
| `AGENT_FLOW_CODEX_INLINE_UNTRACKED` | Nothing. The diff holds what changed since the run started |
| Skills `agent-behavior-constraints`, `skill-agent-mapping`, `graphify-usage`, `personal-kb-usage` | The rules are in the agent files |

**Changed:**

- Options of `/orchestrate` and `--revise` of `/explain` count only before the text. Options of `/orchestrate` also count only when you type them, not when Claude starts the command.
- `/analyze` runs only when you type it.
- `/explain` adds a checksum to the slug of a topic with special characters or more than 40 characters. Running such a topic again [creates a second module](../guides/using-explain.md#module-names).
- `--refresh` of `/deep-dive` has no effect. Every run explores again.
- The Stop hook also checks commits made in the session, entered worktrees, and changes to `*.txt` files outside `docs/`. `.claude/test-command` works in any type of project.
- `/explain` refuses fragments with scripts, event handlers or unknown markup. [Old modules may need a revision](../guides/using-explain.md#what-the-check-refuses).

## Update

```
/plugin marketplace update josix-plugins
/plugin update agent-flow@josix-plugins
```

In a clone, run `git pull`.

## Uninstall

```
/plugin uninstall agent-flow@josix-plugins
```

To remove the files it created in a project, see [Clean up](../reference/state-files.md#clean-up). Also remove the managed block from `.gitignore`, and delete `.claude/observability/` and `explain-out/` if they exist.

## Troubleshooting

| Problem | What to check |
|---|---|
| Commands are missing | `/plugin` lists agent-flow as enabled. With `--plugin-dir`, the path points to the directory that contains `.claude-plugin/` |
| Hooks do nothing | `jq --version` works in the shell that started Claude Code |
| `agentsview` is shown as failed in `/mcp` | Expected without the CLI, see [Using AgentsView](../guides/using-agentsview.md#if-the-server-shows-as-failed) |
| `/orchestrate` stops with "init failed" | The message names the problem, such as an unknown lens |

## Next steps

- [Your First Orchestration](first-orchestration.md)
- [Using Orchestrate](../guides/using-orchestrate.md)
