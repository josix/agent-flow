# State Files Reference

Agent Flow keeps its files in your project's `.claude/` directory. Git ignores the files it writes, through the [managed block](#generated-artifacts-gitignore). It doesn't ignore the Stop hook settings that you write yourself (the second-to-last row), so you can commit and review them. Without a run in progress you can delete any of the files.

| Path | Written by | Content | Keep it? |
|---|---|---|---|
| `orchestration.local.md` | `/orchestrate` | [State and log](#orchestrationlocalmd) of the current or last run | Until the run is over |
| `orchestration.<stamp>.local.md` | `/orchestrate` | An unfinished state that a new run moved aside | To resume that run |
| `agent-flow-diff/` | `scripts/workdir-probe.sh` | The [diffs and file lists](#agent-flow-diff) under review | No |
| `agent-reports/` | Agents | Plans and long reports, in one directory per run | As you like |
| `deep-dive.local.md` | `/deep-dive` | [Codebase context](#deep-divelocalmd) | While it is current |
| `deep-dive.local.md.bak.<stamp>` | `/deep-dive` | Earlier context | No |
| `research-<slug>-<stamp>.local.md` | `/orchestrate`, report-only | A [written report](#research-localmd) | Yes, it is a result |
| `explain-briefs/` | `/explain` | Briefs and fragments of modules | To rebuild the page |
| `.verify-completion-pass` | Stop hook | Fingerprints of states that passed | No |
| `test-command`, `known-test-failures`, `skip-test-verification` | You | [Stop hook settings](hooks.md#settings) | Yes |
| `observability/` | `/analyze`, and hooks up to 1.14 | Database and reports | [Delete old ones](../guides/using-analyze.md#old-databases-may-contain-secrets) |

Outside `.claude/`, `/explain` writes `explain-out/`. The [SessionStart hook](hooks.md#sessionstart) writes a small record to the plugin's data directory.

## orchestration.local.md

Created by `scripts/init-orchestration.sh` and changed by `scripts/update-orchestration-state.sh`. The frontmatter holds the state, and the body is a log.

```yaml
---
active: true
current_phase: "planning"
started_at: "2026-12-19T08:14:24Z"
workdir: "/work/app"
task: "Add rate limiting to the login route"
# task_complexity = task-classification tier (not a code-complexity score)
task_complexity: "implementation"
report_requested: false
intent:
  goal: "Limit failed logins per account"
  description: "..."
  actions: "..."
  constraints: "Existing sessions must keep working"
  assumptions: "Redis is available"
codex:
  available: false
  reason: "off by default; enable with --codex or AGENT_FLOW_CODEX=1"
review_panel: [correctness, security, maintainability, tests]
agentsview:
  available: true
gates:
  exploration:
    status: "passed"
    timestamp: "2026-12-19T08:14:24Z"
  planning:
    status: "pending"
  implementation:
    status: "pending"
  review:
    status: "pending"
  verification:
    status: "pending"
---
```

| Field | Meaning |
|---|---|
| `active` | `true` until the run is closed |
| `current_phase` | `exploration`, `planning`, `implementation`, `review`, `verification` or `complete`. `complete` means that the run has ended, not that it succeeded |
| `workdir` | Absolute path of the directory the run changes and checks |
| `task_complexity` | `trivial`, `exploratory`, `implementation`, `complex` or `research`; `unclassified` at the start |
| `report_requested` | `true` if you asked for a written report |
| `intent` | What every agent receives word for word. Codex gets it from here |
| `codex` | Whether Codex runs, and the reason |
| `review_panel` | The lenses; an empty list means no panel |
| `agentsview` | Whether the CLI was found |
| `gates` | Per phase: `pending`, `in_progress`, `passed`, `failed`, `skipped` or `unverified` |

Text is stored as one quoted line, with line breaks as `\n`, so a task can't add fields.

Files from version 1.14 and earlier have more fields, such as `iteration`, `max_iterations`, `codex_divergence_rounds`, `graph` and `personal_kb`. They are ignored and kept as they are.

### Starting a run

```bash
bash <plugin-root>/scripts/init-orchestration.sh --review-panel none --task-stdin <<'END_OF_TASK'
Add rate limiting to the login route
END_OF_TASK
```

Options are the ones of [`/orchestrate`](commands.md#orchestrate), plus `--workdir <absolute path>`. Use `--task-stdin` for any text you didn't write yourself, so the shell can't interpret it.

A state file that is still active is moved to `orchestration.<stamp>.local.md` first. The same happens if the start fails, so that a failed start can't pick up an older Codex opt-in.

### Updating it

| Option of `update-orchestration-state.sh` | Effect |
|---|---|
| `--phase <phase>` | Enter a phase |
| `--gate-result <passed\|failed\|skipped\|unverified>` | Result of the phase being left |
| `--agent <name>`, `--message <text>` | Add a log entry. `--message-stdin` reads the text from standard input |
| `--set-task-complexity <tier>`, `--set-report-requested <true\|false>` | Set the field |
| `--set-intent-<key> <text>` | Set an intent field. `--set-intent-stdin <key>` reads it from standard input |
| `--complete` | Close the run |

`--iteration` and `--set-codex-divergence-rounds` are ignored and will be removed. One call can read only one value from standard input.

## agent-flow-diff

Each review writes two files, named after the two snapshots they compare:

- `<base>-<tree>.diff`: the diff that all reviewers read. Its first line holds the `scope_id` and its last line the `end_id`; reviewers return both. The comment lines at the top say what the diff leaves out.
- `<base>-<tree>.files`: the names of the reviewed files, used to check later that they haven't changed.

The diffs contain your source code. The directory has its own `.gitignore`, so Git ignores it even without the managed block. If `.claude` or this directory is a symbolic link, the probe stops instead of writing elsewhere. Delete the directory whenever no run is active.

## deep-dive.local.md

Created by `scripts/init-deep-dive.sh` and filled by `scripts/compile-deep-dive.sh`.

| Field | Meaning |
|---|---|
| `generated` | Time of the run |
| `scope`, `focus_path` | `full`, or `focused` with the path |
| `phase` | `initializing`, `compilation` or `complete`. Only `complete` is used by other commands |
| `phases` | `pending`, `in_progress` or `complete` per step |

Sections: Repository Overview, Purpose & Use Cases, Architecture Map, Key Flows, Conventions, Anti-Patterns, Gotchas & Failure Modes, Key Files Quick Reference, Agent Notes.

`compile-deep-dive.sh` replaces only the sections you pass and keeps the rest. Pass markdown from a file:

```bash
bash <plugin-root>/scripts/compile-deep-dive.sh --key-flows-file notes/key-flows.md
```

Every section option has both forms, `--<section> <text>` and `--<section>-file <path>`; `--help` lists them. `--mark-complete` is refused, and changes nothing, while the overview, architecture, conventions, anti-patterns or quick reference is still empty.

## research-*.local.md

Created by `scripts/init-research-report.sh` and filled by `scripts/compile-research-report.sh`. The name contains a short form of the goal and a UTC time, so reports never overwrite each other.

Sections: Summary, Findings, Plan / Recommendations, Open Questions, Sources & Evidence. `status` is `complete` once Summary, Findings and, for `scope: research`, the plan are filled. Sections are passed in the same way as for the deep-dive, with `--<section>-file`. A section may contain its own `##` headings.

## Generated artifacts and .gitignore { #generated-artifacts-gitignore }

Agent Flow adds this block to your project's `.gitignore` the first time a command runs:

```
# >>> agent-flow managed (do not edit) >>>
# Generated by agent-flow commands (orchestrate / deep-dive / explain).
# To opt out, set AGENT_FLOW_NO_GITIGNORE=1 and remove this block; otherwise it comes back.
.claude/*.local.*
.claude/.verify-completion-pass
.claude/agent-flow-diff/
.claude/agent-reports/
.claude/codex/
.claude/explain-briefs/
.claude/observability/
.agentic-retrieval/
graphify-out/
explain-out/
# <<< agent-flow managed <<<
```

Text outside the block stays as it is. `graphify-out/`, `.claude/codex/` and `.claude/observability/` are listed so that leftovers of earlier versions don't get committed.

The file isn't touched when it is a symbolic link, when `AGENT_FLOW_NO_GITIGNORE` is set, or when there is no `.gitignore` and the project isn't a Git repository. To keep the block out for good, set that variable: a block you delete comes back with the next command.

## Clean up

```bash
rm -f .claude/orchestration.local.md .claude/deep-dive.local.md
rm -rf .claude/agent-flow-diff .claude/agent-reports
```

Don't use `.claude/*.local.*` for this. It also matches `settings.local.json`, which holds your own settings, and your research reports.

## Related documentation

- [Commands](commands.md)
- [Hooks](hooks.md)
