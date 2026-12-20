# Quick Start

## Install

In Claude Code:

```
/plugin marketplace add josix/agent-flow
/plugin install agent-flow@josix-plugins
```

You need `jq` and `git`. For other ways to install, see [Installation](installation.md).

## Run a task

Open Claude Code in your project and describe the change:

```
/orchestrate Add input validation to the registration form
```

The orchestrator tells you which profile it chose. Agents then explore, plan, implement, review and test. You may be asked one question about the task, to confirm the plan of a complex change, and to approve the workflow that runs the implementation.

For an empty directory, follow [Your First Orchestration](first-orchestration.md).

## Read the result

The first line of the report says whether the change is done. A fully checked run ends with:

```
<orchestration-complete>TASK VERIFIED</orchestration-complete>
```

Without that marker the change is not verified, and the report says why: open findings, a check that couldn't run, or a question for you. See [Results](../guides/using-orchestrate.md#results).

## Useful next commands

| You want to | Command |
|---|---|
| Understand an unfamiliar repository first | `/deep-dive`, then `/orchestrate --use-deep-dive <task>` |
| Get an answer or a comparison instead of a change | `/orchestrate investigate why <something happens>` |
| Learn one topic from an interactive page | `/agent-flow:explain <topic>` |

Options such as `--use-deep-dive` go before the task text.

## Good to know

- Files that Agent Flow creates are ignored by Git. It adds a block to your `.gitignore` [for that](../reference/state-files.md#generated-artifacts-gitignore).
- A [hook](../reference/hooks.md#stop) runs your tests before Claude finishes a turn that changed code, also outside `/orchestrate`.
- Your code isn't sent to another provider unless you [enable Codex](../guides/using-codex-review.md).

## Next steps

- [Using Orchestrate](../guides/using-orchestrate.md)
- [The "Subagents LIE" Principle](../concepts/subagents-lie.md)
