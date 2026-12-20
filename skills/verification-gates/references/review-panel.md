# Review Panel

Read by `/orchestrate` to explain or report a panel's result. `workflows/implement-review-verify.js` runs the panel. It
isn't run by hand: if the workflow is unavailable, the report lists the panel as not run.

## When it runs

In the `standard` and `thorough` profiles, with the lenses in the state file's `review_panel`: all four by default, changed
with a leading `--review-panel <list|none>` or `AGENT_FLOW_REVIEW_PANEL`. The `fast` profile has no panel.

## Who reviews

Lawliet runs static analysis and checks the intent. Each lens is an `agent-flow:Panelist`, an agent that can only read
(Read, Grep, Glob), so a reviewer can't change what it reviews. Every reviewer reads the same prepared diff and returns the
`scope_id` from its first line and the `end_id` from its last. A review without both doesn't count as having run. For
Lawliet the workflow asks once more, and without his review the run ends `unverified`. It also asks again when he objects
because of checks that ran in another directory or without a fingerprint.

| Lens | Looks for |
|---|---|
| `correctness` | logic errors; edge cases (empty, null, boundaries, ordering, concurrency, reruns); error handling that hides failures; data consistency |
| `security` | secrets and credentials; permissions; injection; guards on deletes, production operations and other irreversible writes; missing dry-run, confirmation or rollback |
| `maintainability` | fit with the repository's architecture and patterns; duplication; naming; unnecessary complexity |
| `tests` | whether new and changed behaviour is tested; tests that assert real behaviour, not mocks; a regression test for the bug being fixed |

## Cross-examination

1. ERROR and WARNING findings from Lawliet, the lenses and Codex (when enabled) are pooled. Those at the same `file:line`
   become one, with the higher severity and all its authors.
2. Each finding goes to the eligible voters: Lawliet's angle and every lens that didn't raise it. A Panelist casts each vote
   after reading the cited code: `ACCEPT`, `REJECT`, or `MODIFY` (real, but the issue or fix should differ).
3. An ERROR is dropped only if more than half of the eligible voters reject it; a WARNING if at least half do. `MODIFY` is
   not a rejection, and its note goes to Loid.
   A finding with several authors counts each further author as one more vote to keep it.
4. A voter that fails or skips a finding still counts as eligible, so a missing vote never helps to drop anything.

Some things are never voted on: an intent mismatch, and failed checks. INFO findings are advisory and start no fix round.

After a fix round, a reviewer reads only the fix if his earlier reviews counted and cover everything before it. Anyone else
reads the whole change again. New findings go through the same vote, and votes are always cast on the whole change.

## Fresh re-review

When a round leaves nothing open and the evidence is complete (a missing tool or a gap ends the run as `unverified`
instead), the run doesn't end yet. Fix rounds read only the fix, so a problem that the first round missed would
rarely be found later. New reviewers now read the whole change:

- **Who:** Lawliet and each configured lens, as new agents, in parallel. Codex takes no part. Lawliet only reviews:
  types, lint, tests and build already ran on these files, and he gets no preambles.
- **What they aren't told:** earlier findings, rejections, the round, or that an earlier review passed. Each reviewer gets
  one of five angles (from the callers backwards; assume one serious bug and look for the counterexample; from the last
  file to the first, comparing what each part promises with what it does; what is missing; data and state through
  errors, retries and a second run). Nobody shares one within a pass, and the next pass brings each of them another one.
- **Vote:** every ERROR or WARNING goes to the vote, also one that resembles a finding rejected before: the script
  can't recognise those reliably, and the voters aren't told about earlier rejections. An intent mismatch or an
  objection without `file:line` goes to Loid without a vote.
- **Count:** a pass is clean when everyone answered validly, nothing was kept, and the reviewed files didn't change
  during it. `standard` needs 1 clean pass, `thorough` 2 in a row, `fast` none. A kept finding goes to a fix round (or
  ends the run `capped` when none is left) and starts the count again. It never earns the automatic extra round. A
  reviewer that is lost or invalid after one more attempt is no clean pass: the run ends `unverified` with `gap`
  `no_fresh_review`. If a file outside the review changed during a pass, a caveat says so: the pass counts, but nobody
  reviewed that file.

## What the report must show

- **Rejected by the review panel**: each entry of `panel.rejected` with its authors, its `rule` (for example "3 of
  4 reject") and each voter's reason, so the user can overrule the panel.
- **Fresh re-review**: `fresh` (`needed`, `clean`, `passes`, `added`) and, per pass, `history[].fresh[]` with what it
  `added`. Name the kept findings that only the panel raised (`history[].panel_only`) and, per reviewer, what was raised
  against kept (`history[].raised` and `kept`). `panel_only` includes what a fresh pass found; `open`, `errors`, `gap`, `raised` and
  `kept` of a round describe it before its fresh passes. `fresh[].angles` has the number of each reviewer's angle.
  `history`, `fresh` and `agents` describe one launch, so add them up over a relaunch.
- **Review degraded**: each entry of `review_degraded`. A run with a degraded review is "done with caveats", so name it in
  the first line.
