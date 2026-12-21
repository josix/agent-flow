# Commands Reference

| Command | Purpose | Result |
|---|---|---|
| [`/orchestrate`](#orchestrate) | Carry out a task with review and verification | Changed files and a report, or a written report |
| [`/deep-dive`](#deep-dive) | Map a repository for later runs | `.claude/deep-dive.local.md` |
| [`/explain`](#explain) | Build an interactive page about one topic | `explain-out/index.html` |
| [`/analyze`](#analyze) | Deprecated: report on past sessions | `.claude/observability/report.md` |

If another plugin has a command with the same name, use the full name, such as `/agent-flow:orchestrate`.

## /orchestrate

```
/orchestrate [--use-deep-dive] [--codex] [--review-panel <list|none>] <task>
```

| Option | Default | Effect |
|---|---|---|
| `--use-deep-dive` | off | Start from `.claude/deep-dive.local.md` |
| `--codex` | off | Add Codex as a reviewer. [Your diff leaves the machine](../guides/using-codex-review.md#what-leaves-your-machine) |
| `--review-panel <list\|none>` | all four lenses | Comma-separated list of `correctness`, `security`, `maintainability`, `tests`, or `none` |

Options count only when you type them, before the task. Claude can start `/orchestrate` itself when you ask for it in words, but then it adds no options: to use `--codex`, type the command. `--max-iterations <n>` is ignored and will be removed.

Guide: [Using Orchestrate](../guides/using-orchestrate.md), with profiles, phases and results.

## /deep-dive

```
/deep-dive [--full | --focus=<path>]
```

| Option | Effect |
|---|---|
| `--full` | Explore the whole repository. This is the default |
| `--focus=<path>` | Explore only this path |

Every run explores again and archives the old file. `--refresh` is accepted and has no effect.

Guide: [Using Deep-Dive](../guides/using-deep-dive.md).

## /explain

```
/agent-flow:explain <topic>
/agent-flow:explain --revise <slug>
```

`--revise` rewrites an existing module and counts only at the beginning.

Guide: [Using Explain](../guides/using-explain.md).

## /analyze

Deprecated in favour of [AgentsView](../guides/using-agentsview.md). Without arguments it loads all sessions and prints a report. It runs only when you type it.

Guide: [Using Analyze](../guides/using-analyze.md), including how to delete old databases that may contain secrets.

## Environment variables

Set them before you start Claude Code, because hooks and scripts inherit its environment.

| Variable | Effect |
|---|---|
| `AGENT_FLOW_REVIEW_PANEL` | Default for `--review-panel` |
| `AGENT_FLOW_CODEX` | `1`, `true`, `on` or `yes` enables Codex, like `--codex`. Ignored when a settings file in the project's `.claude/` sets it |
| `AGENT_FLOW_NO_CODEX` | Any non-empty value disables Codex, even with `--codex` |
| `AGENT_FLOW_CODEX_MODEL` | Model for Codex. Default: the `model` in `~/.codex/config.toml`, else the CLI's own |
| `AGENT_FLOW_CODEX_TIMEOUT` | Seconds before a Codex review is stopped. Default: 480 |
| `AGENT_FLOW_CODEX_MAX_FILE_BYTES` | Added files above this size are listed by name in the review diff. Default: 100000. Applies to all reviewers |
| `AGENT_FLOW_CODEX_MAX_DIFF_CHARS` | Above this size the review diff, counted with its line numbers, is replaced by a file list. Default: 800000. Applies to all reviewers |
| `AGENT_FLOW_NO_AGENTSVIEW` | Any non-empty value turns off session history |
| `AGENT_FLOW_NO_GITIGNORE` | Any non-empty value stops Agent Flow from editing your `.gitignore` |

## Related documentation

- [State Files](state-files.md)
- [Hooks](hooks.md)
- [Agents](agents.md)
