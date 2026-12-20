# Data Flows

How information moves through the commands and the Stop hook. For the meaning of each phase and status, see [Using Orchestrate](../guides/using-orchestrate.md).

## /orchestrate

```mermaid
sequenceDiagram
    participant U as User
    participant O as Main session
    participant ST as State file
    participant RS as Riko, Senku
    participant W as Workflow
    participant L as Loid
    participant V as Reviewers, Alphonse

    U->>O: Task
    O->>ST: init: task, workdir, options
    O->>ST: intent, tier
    O->>RS: Intent, workdir
    RS-->>O: Findings, then plan file
    O->>W: Intent, plan, profile, workdir
    W->>W: Probe: base snapshot
    loop Until done or capped
        W->>L: Plan, or all open findings
        L-->>W: Items done or skipped, directory
        W->>W: Probe: diff, file hash
        W->>V: Intent, diff path, commands
        V-->>W: Findings, check results, fingerprints
        W->>W: Vote, judge evidence
    end
    loop Until enough clean passes, or a finding
        W->>V: Fresh review: whole diff, no earlier findings, other angle
        V-->>W: Findings
        W->>W: Vote, probe after the pass
    end
    W-->>O: Status, findings, checks, caveats
    O->>O: Probe again and compare
    O->>ST: Close
    O->>U: Report
```

### What is passed on

| From | To | Data |
|---|---|---|
| Main session | Every agent | The intent, word for word |
| Riko | Senku | Findings with `file:line`, or the path of the report |
| Senku | Loid | Plan file under `.claude/agent-reports/` |
| Probe | Workflow | Directory identity, snapshot, hash of the reviewed files, diff path and its two IDs, what the diff leaves out, configured checks |
| Workflow | Lawliet, Panelist, Codex | Path of the same diff. After a fix round, only the fix |
| Workflow | Lawliet, Panelist (fresh pass) | Path of the whole diff and an angle, no earlier findings or rejections, no Codex |
| State file | Codex | Task and intent |
| Lawliet, Alphonse | Workflow | Each check with command, exit code, output and fingerprints |
| Workflow | Loid | Adopted findings and failed checks, each with an ID |
| Workflow | Main session | `status`, `open_findings`, `checks`, `caveats`, `review_degraded`, `loid_incomplete`, rejected findings with votes, `agents`, `fresh`, and per round what each reviewer raised and kept |

The comments at the top of `workflows/implement-review-verify.js` list all arguments and results.

A workflow launch remembers nothing of an earlier one. When the orchestrator relaunches after your answer, it passes the round count, the base snapshot, the last reviewed snapshot and the open findings back in. If nothing changed since that snapshot, nothing was fixed, and the findings stay open.

### From finding to fix

```mermaid
flowchart TB
    F["Findings: Lawliet, lenses, Codex"] --> S{"ERROR or WARNING?"}
    S -->|No| I[Advisory]
    S -->|Yes| P{"Panel?"}
    P -->|Yes| V{"Vote"}
    P -->|No| O[Open finding]
    V -->|Adopted| O
    V -->|Rejected| R["Report, with votes"]
    X["Failed checks, intent mismatch"] --> O
    O --> N{"Round left?"}
    N -->|Yes| L["Loid fixes all in one batch"]
    N -->|No| C["capped"]
```

Missing tools, environment blocks and missing evidence never go to Loid. If nothing else is open, the run ends as `unverified`.

If nothing is open and the evidence is complete, fresh passes follow: new reviewers read the whole diff, and what they raise goes through the same vote. A kept finding starts a fix round and the count of clean passes again.

## /deep-dive

```mermaid
flowchart LR
    R["Rikos, one aspect each"] --> F["riko-aspect.md files"]
    F --> S[Senku]
    S --> T["One file per section"]
    T --> C["compile-deep-dive.sh"]
    C --> D[".claude/deep-dive.local.md"]
    D -.-> O["/orchestrate --use-deep-dive, /explain"]
```

Reports pass through files, so long ones aren't cut off and no shell interprets their text.

## /explain

```mermaid
flowchart LR
    R["Riko: scope"] --> S["Senku: curriculum file"]
    S --> W["Speedwagon: brief and fragment"]
    W --> L["Lint"]
    L -->|passes| A["explain-out/index.html"]
    L -->|fails| W
```

## Stop hook

```mermaid
flowchart TB
    A["Claude is about to finish"] --> B{"Bypass file, or already<br/>blocked this turn?"}
    B -->|Yes| Z[Finish]
    B -->|No| C{"Workflow, subagent or<br/>teammate running?"}
    C -->|Yes| Z
    C -->|No| D["Project directory,<br/>then the entered worktree"]
    D --> E{"New changes that<br/>haven't passed yet?"}
    E -->|No| Z
    E -->|Yes| T["Run tests and type checks"]
    T -->|pass| K["Remember the state"] --> Z
    T -->|fail| X["Block with the last lines of output"]
    T -->|out of time| N["Notice: not verified"] --> Z
```

Details and settings: [Hooks Reference](../reference/hooks.md#stop).

## Related documentation

- [Architecture Overview](overview.md)
- [State Files](../reference/state-files.md)
