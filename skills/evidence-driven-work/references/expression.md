# Expression

Templates for sections 7 and 8 of the skill. Write for a human who has not been watching.

## First line

The first line of a completion report is one of these. This is the only list; other files refer to it.

| First line | When |
|---|---|
| **Done** | The work is finished and its checks passed. For a report-only run: the report is written |
| **Done with caveats**, naming each | Checks passed, but the reader should know something first, e.g. "Done, but the security reviewer did not run". Also when the user accepted open findings |
| **Implemented, not verified**, with the reason | The change is made, but the checks did not prove that it works, e.g. "Implemented, not verified: the tests could not run, requires-python >=3.10 but Python is 3.9" |
| **Not done**, with the reason | Anything else, e.g. stopped at the review cap with 2 open findings, or a report with empty sections |

A reader who stops after this line must not come away thinking that something was checked when it wasn't.

## Completion report

1. The first line.
2. What changed (links, hashes).
3. What was deliberately left alone, and why.
4. Side effects.
5. What is pending.

In `/orchestrate`, add the background and purpose, each check with its exact command and result, and the Intent Ledger. `<orchestration-complete>TASK VERIFIED</orchestration-complete>` follows only when the run was verified, that is `complete` with a passed re-check. In every other case leave it out, because it tells the user that the work was checked.

Subagents whose output is parsed (Lawliet, Alphonse) don't use this template: their verdict and check lines keep the exact form and position their agent definition gives them, and the narrative goes in the prose around them.

## Narrative report

```
Headline: <outcome in one sentence>
Background: <the situation and why it mattered>
What changed: <the change>
Purpose: <why this approach>
Impact: <effect, with evidence>
Terms: <only terms the reader may not know>
Pending: <what remains>
```

## Proposal

```
背景 Background: <the situation>
痛點 Pain points: <each with a number>
解方 Solution: <what we will do>
指標 Metrics: <current → target → how it is measured>
```

## Before / after

Before: "Optimised the thing (big win!!) via SMJ->BHJ; see table below :tada:" followed by a decorated grid.

After: "The nightly merge now finishes in 9 minutes instead of 25. Background: the merge shuffled both sides of a join (a join that redistributes all rows across machines). Change: the small side is now sent whole to every machine instead. Purpose: remove the shuffle cost. Impact: run 1234 took 9 minutes against a 25 minute baseline over the previous 7 runs. Pending: apply to the second job."
