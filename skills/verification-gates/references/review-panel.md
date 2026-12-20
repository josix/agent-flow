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

## What the report must show

- **Rejected by the review panel**: each entry of `panel.rejected` with its authors, its `rule` (for example "3 of
  4 reject") and each voter's reason, so the user can overrule the panel.
- **Review degraded**: each entry of `review_degraded`. A run with a degraded review is "done with caveats", so name it in
  the first line.
