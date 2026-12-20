# Using Orchestrate

`/orchestrate` takes a task from your request to a checked result. Agents explore, plan, implement, review and verify, and the report tells you what was proven and what wasn't.

```
/orchestrate Add password reset with email verification and 24-hour expiry
```

## When to use it

Use it for changes you want reviewed and verified: features, bug fixes with an unknown cause, refactoring, anything that touches several files.

For a question, ask Claude directly. To get to know a repository, use [`/deep-dive`](using-deep-dive.md).

## Options

Options count only at the very beginning, before the first other word:

```
/orchestrate --codex --review-panel security,tests Add rate limiting to the login route
```

| Option | Effect |
|---|---|
| `--use-deep-dive` | Build on the context from an earlier `/deep-dive` |
| `--review-panel <list\|none>` | Choose the lenses of the [review panel](#review-panel), or turn it off |
| `--codex` | Add [Codex](using-codex-review.md) as a reviewer for this run. It sends your diff to OpenAI |

The same words later in the text are part of the task. A request that mentions `--codex` in a sentence doesn't send code anywhere. You can also ask for a run in words, and Claude starts the command, but it then adds no options. The first status line says whether Codex is on. `--max-iterations <n>` is accepted and ignored for one more release.

## Profiles

The orchestrator chooses a profile from the size and risk of the task and tells you which one and why. There is no option for it. The first row that matches applies:

| Profile | When | What runs | Fix rounds |
|---|---|---|---|
| report-only | Nothing is to be changed: you ask a question, want a comparison, or ask only for a written report | Exploration, planning where needed, then a [report](#report-only-runs) | none |
| `thorough` | Six or more files, or it touches authentication, security, payments, data migration, concurrency, or a public API or schema | Everything | 3 |
| `fast` | A trivial change, or a change in one or two known files | No exploration, plan, panel or Codex. Lawliet and Alphonse still run | 1 |
| `standard` | Everything else | Everything | 2 |

A run can move up a profile when the work turns out wider or riskier, never down.

## What happens

```mermaid
flowchart TB
    A["Intent: goal, constraints, assumptions"] --> B["Phase 1: Riko explores"]
    B --> C["Phase 2: Senku plans"]
    C --> D["Phase 3: Loid implements"]
    D --> E["Phases 4 and 5 in parallel:<br/>Lawliet, panel, Alphonse, optional Codex"]
    E -->|"something to fix, rounds left"| D
    E -->|"finished"| F["Phase 6: re-check, report"]
```

1. **Intent.** Your request becomes a goal, description, actions, constraints and assumptions. If you name a ticket and a tool for it is available, its acceptance criteria become constraints. You get at most one question. Every agent receives the same text.
2. **Explore.** Riko finds the files, patterns and dependencies. For audits and wide changes, [several explorers](#swarm-exploration) work in parallel.
3. **Plan.** Senku writes the plan to this run's own directory, `.claude/agent-reports/run-<id>/`. For a complex task you are asked once to confirm it.
4. **Implement, review, verify.** These phases run as the workflow `implement-review-verify`, which applies the round cap, the vote and the evidence rules in code. Claude Code may ask you to approve it.
5. **Report.** The orchestrator checks that the files are still the ones that were reviewed, then reports.

If the code contradicts an assumption the plan depends on, the run stops and asks you.

The run changes and checks one directory, the root of your repository by default. If the change belongs in another checkout, say so in the task. A run that edits or tests a different directory doesn't count.

## Results

The first line of the report is one of: done, done with caveats, implemented but not verified, or not done. The run is closed in the state file in every case, with the result of each phase.

| Run status | Meaning | What you can do |
|---|---|---|
| `complete` | Every configured check passed on the reviewed files, and nothing is open | Read the caveats, if any |
| `capped` | Findings are still open and no fix round is left | Decide on the listed findings |
| `unverified` | Nothing is left to fix, but the checks don't prove that the change works | See [why a run is unverified](../concepts/evidence-based-verification.md#when-a-run-is-unverified) |
| `escalation` | The code contradicts an assumption | Answer the question; the run continues |
| `blocked` | The run couldn't proceed, for example because of a wrong directory | Read the reason and correct the input |

Only a `complete` run whose re-check passes ends with the marker `<orchestration-complete>TASK VERIFIED</orchestration-complete>`.

"Done with caveats" names what you should know before you rely on the result: a reviewer that didn't run, a skipped plan item, a project without tests, or changes that [the review couldn't see](../concepts/evidence-based-verification.md#what-the-probe-cant-see).

### Fix rounds

Open ERROR and WARNING findings and failed checks go to Loid in one batch. Afterwards the reviewers read only the fix, and all checks run again. A reviewer whose last review didn't count reads the whole change. When the cap is reached, one more round is allowed if the last one reduced the number of open ERRORs. Otherwise the run ends as `capped` and lists what is open.

## Swarm exploration

One explorer misses things when the question is broad. For an audit, an inventory, or a `thorough` change across three or more separate areas, `/orchestrate` starts the workflow `explore-converge` instead of a single Riko:

1. One Riko per area explores in parallel, with two to six areas.
2. Another Riko tries to refute each key finding. Only confirmed findings count.
3. The next round looks for what is still missing. The exploration ends as `converged` when a complete round confirms nothing new, and as `capped` after three rounds that still brought something.

You don't need an option for this. Ask for the audit, and the first lines of the run name the areas and the maximum number of agents: 12 for two areas, 36 for six. `converged` means that another look found nothing new. It doesn't prove that nothing is missing.

Only exploration and review run as a swarm. One agent, Loid, makes the changes, so that edits can't overwrite each other.

## How many agents a run starts

Every agent counts against your usage limits. With all four lenses, one round of the workflow takes up to 14 agents: Loid, the probe before and after the checks, Lawliet, Alphonse, four lenses and five votes. If every round is needed, the workflow starts about:

| Profile | Agents |
|---|---|
| `standard` | 43 |
| `thorough` | 57 |

Exploration and planning come on top. So do Codex (one agent per round), repeated attempts, and an extra round. Most runs need fewer, because a run stops as soon as nothing is open, and a vote is held only when there is a finding to judge.

Claude Code shows a `Large workflow` warning on the progress line when a run starts more than 25 agents or is projected to use more than 1.5 million tokens. A run with several fix rounds can reach that. The warning doesn't stop or limit the run. If you set a [workflow size guideline](https://code.claude.com/docs/en/workflows#set-a-size-guideline), its agent count replaces the 25. To end a run, open `/workflows`.

To start fewer agents, choose fewer lenses or `--review-panel none`.

## Review panel

In `standard` and `thorough` runs, up to four lenses review the change next to Lawliet:

| Lens | Looks for |
|---|---|
| `correctness` | Logic errors, edge cases, hidden failures, data consistency |
| `security` | Secrets, permissions, injection, unguarded deletes and other irreversible writes |
| `maintainability` | Fit with the existing design, duplication, needless complexity |
| `tests` | Missing tests, tests that only check mocks, missing regression tests |

Reviewers then vote on findings they didn't raise, after reading the cited code. An ERROR is dropped only if more than half of the eligible voters reject it, a WARNING if at least half do. A missing vote never helps to drop a finding. Failed checks and a mismatch with your intent are never voted on.

The report lists every rejected finding with the votes and reasons, so you can overrule the panel.

Choose lenses per run with `--review-panel security,tests`, or set a default with `AGENT_FLOW_REVIEW_PANEL`. With `--review-panel none` only Lawliet reviews.

## Report-only runs

```
/orchestrate investigate why auth tokens expire early
```

A question or comparison ends in a report instead of a code change. The report is written to `.claude/research-<slug>-<stamp>.local.md`, which Git ignores, and stays there until you delete it. It ends with `<research-report-complete>` instead of the marker for a verified run. Say "go ahead" afterwards to implement its plan. That starts a new run, which gets its own profile, with review and verification. Options typed for the report don't carry over.

If you ask for a report and a change together, the run makes the change, and the report is part of it.

## Without the workflow

When workflows are disabled or the workflow can't be found, the orchestrator runs a reduced version: one implementation, one review by Lawliet, verification by Alphonse, and one fix round. The panel and Codex don't run, and the report's first line says so.

On the Pro plan, Claude Code keeps workflows off until you turn them on: open `/config` and switch on **Dynamic workflows**, or set `"enableWorkflows": true` in `~/.claude/settings.json`. If you changed plans and workflows are still missing, `claude auth status` may show the old plan; run `/login` again. A full run starts [many agents](#how-many-agents-a-run-starts), which count against your usage limits.

If you decline the workflow, the orchestrator stops and asks how to go on. It doesn't make the same edits another way.

## Check on a run

```bash
grep -E '^(active|current_phase|workdir):' .claude/orchestration.local.md
```

Use `/workflows` to see the agents of a running workflow. A new `/orchestrate` moves an unfinished state file aside and says where. All fields are in [State Files](../reference/state-files.md#orchestrationlocalmd).

## Tips

- Name the outcome and the limits: "must not change the public API" becomes a constraint that the review checks.
- Run `/deep-dive` first in a repository you don't know, then use `--use-deep-dive`.
- Split a very large task. A run that ends as `capped` is often too wide.
- If a run ends as `unverified` because of the environment, fix that first. Running the task again won't help.

## Related documentation

- [Commands Reference](../reference/commands.md#orchestrate): syntax and environment variables
- [Evidence-Based Verification](../concepts/evidence-based-verification.md): what counts as proof
- [Using Codex Co-Review](using-codex-review.md): the optional second model
