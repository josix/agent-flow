# System Architecture Overview

Agent Flow is a Claude Code plugin made of prompts, one workflow script, hooks and shell scripts. Commands route a task, agents do the work, and code rather than a model decides whether the result counts as verified.

```mermaid
flowchart TB
    U[User] --> C["Commands<br/>orchestrate, deep-dive, explain, analyze"]
    C --> M["Main session<br/>routes, decides, reports"]
    M --> R[Riko] & S[Senku]
    M --> W["Workflow<br/>implement-review-verify"]
    W --> L[Loid]
    W --> LW["Lawliet, panel,<br/>Codex if enabled"]
    W --> A[Alphonse]
    P["workdir-probe.sh<br/>diff and fingerprints"] --> W
    M <--> ST["State files<br/>.claude/"]
    H["Hooks"] -.-> M
```

## Parts

| Part | Where | What it does | Reference |
|---|---|---|---|
| Commands | `commands/*.md` | Instructions for the main session | [Commands](../reference/commands.md) |
| Agents | `agents/*.md` | Roles with their own model and tools | [Agents](../reference/agents.md) |
| Workflow | `workflows/implement-review-verify.js` | Runs Phases 3 to 5 and decides the status | [below](#the-workflow) |
| Exploration workflow | `workflows/explore-converge.js` | Runs several explorers in rounds for audits and wide changes | [Guide](../guides/using-orchestrate.md#swarm-exploration) |
| Skills | `skills/*/` | Knowledge that is loaded when needed | [Skills](../reference/skills.md) |
| Hooks | `hooks/` | Act at fixed points of every session | [Hooks](../reference/hooks.md) |
| Scripts | `scripts/` | State, probe, reports, Codex helper, tests | [State Files](../reference/state-files.md) |
| MCP server | `.claude-plugin/plugin.json` | AgentsView session history; optional | [Using AgentsView](../guides/using-agentsview.md) |

The [code retrieval](../guides/using-retrieval.md) tools come from a separate plugin.

## The main session

The main session is the orchestrator. It turns the request into an intent, classifies it, chooses a [profile](../guides/using-orchestrate.md#profiles), dispatches Riko and Senku, launches the workflow and writes the report. It doesn't edit code during a run, because nobody would review that edit.

User text and agent replies reach scripts only through quoted heredocs or files, so a shell never interprets them.

## The workflow

`implement-review-verify` is a JavaScript workflow. It dispatches agents and judges what they return, but it can't run commands or read files itself. In each round:

1. An agent runs the probe, and Loid implements or fixes.
2. The probe runs again and writes the diff.
3. Lawliet, the panel lenses, Alphonse and optionally Codex work in parallel.
4. The panel votes on the findings.
5. The script combines findings and check results. With something open it starts a fix round or ends the run. With nothing open and complete evidence it starts [fresh re-review](../guides/using-orchestrate.md#fresh-re-review) passes by new reviewers, and the run is `complete` only after 1 (`standard`) or 2 in a row (`thorough`) were clean.

The script owns whatever must not depend on judgment: the round cap, the vote count, which evidence is accepted, and the final status. Every path ends in one of five [statuses](../guides/using-orchestrate.md#results). `scripts/model-check-workflow.js` replays the script over the combinations of agent outcomes and checks these rules.

## Layers of verification

| Layer | What it catches |
|---|---|
| Loid's targeted checks | Simple mistakes, before anyone else spends time on them |
| Lawliet and the panel | Design, logic and security problems; a change that misses the intent |
| Alphonse | Failing tests and builds |
| The [evidence gate](../concepts/evidence-based-verification.md) | Checks that didn't run, or ran elsewhere or on other code |
| The re-check in Phase 6 | Files that changed after the review |
| The Stop hook | Failing tests, in every session and without relying on an agent |

## Security boundaries

- **Nothing leaves Claude Code by default.** Codex is the only part that sends code to another provider, and only [when you opt in](../guides/using-codex-review.md#what-leaves-your-machine). The deprecated `/analyze` can export recorded events to a server that you configure. Riko can use the web for research.
- **Secrets stay out of reviews.** Files with secret-like names are left out of the diff, and a hook refuses edits to them.
- **The panel can't write.** Other agents with Bash are limited by instruction only.
- **Text isn't instruction.** Agents treat tickets, code and transcripts as data.

## Related documentation

- [Data Flows](data-flows.md): who passes what to whom
- [Design Decisions](design-decisions.md): why it is built this way
