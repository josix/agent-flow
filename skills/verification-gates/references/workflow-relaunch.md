# Relaunching the Workflow

Read by `/orchestrate` before it launches `implement-review-verify` a second time in one run.

A launch remembers nothing of the one before. Whatever you leave out is lost: open findings disappear from the
report, the round count starts over, and edits made by the first launch can fall outside the review.

## What to pass

Pass all arguments of the first launch again, with the corrections, plus these fields from its result:

| Argument | From the result |
|---|---|
| `start_round` | `rounds_used` |
| `review_base` | `review_base` |
| `withheld_id` | `withheld_id` |
| `prior_tree` | `tree`, the directory as it was when the open findings were last judged |
| `prior_findings` | `open_findings`, as the array, even when it is empty |
| `prior_incomplete` | `loid_incomplete` |
| `prior_degraded` | `review_degraded` |
| `prior_rejected` | `panel.rejected`, or `[]` when `panel` is null |

`fix_rounds` is one of the first launch's arguments, so pass it again if it was set: without it the profile's cap applies.

`caveats` and `advisory` have no argument. Keep those of the earlier launch and report them together with the new
ones. `history`, `fresh` and `agents` describe one launch, so add them up over all launches of the run. Every launch
starts with Loid, so its count of clean fresh passes starts at 0 and the fresh reviewers read the whole change again.

A finding can only be closed by a change. If nothing in the directory differs from `prior_tree` after Loid's pass, every
prior finding stays open, also a failed check that passes now: on the same code that means a flaky test or a changed
environment. `prior_tree` is taken after the checks, so a report that they wrote doesn't count as a change, and edits that
the user made between the launches do. In a git repository, a launch with non-empty `prior_findings` and no `prior_tree`
ends `blocked` before Loid starts, because nothing could show that a finding was fixed.

Never lower `start_round`: it is what keeps a run from looping. `review_base` is the state before the first edit, so
don't replace it with a newer tree. `withheld_id` does the same for files that nobody reviews, such as `.env` or
`.claude/`: with it, a change from the first launch stays in the caveats of the next.

## When

| Earlier result | Relaunch? |
|---|---|
| `escalation` | Yes, once the user has answered. Put the corrected assumptions in `intent`, and in the state file. If the approach changes, have Senku revise the plan first |
| `capped`, and the user asked for a fix | Yes, with `extra_round: true`. It runs exactly one more fix round, which counts in `rounds_used`, and only the user can grant it. Leave `extra_round` out in every other case |
| `capped`, otherwise | No. The cap is the answer |
| `unverified` | Only after the cause is gone, for example when the user installed the tool. For `no_review` and `no_fresh_review`, one relaunch is fine. For `objection`, show the user Lawliet's words; if they agree with him, relaunch with those words as `prior_findings`. In every case set `plan` to "The change is already in the working tree. Check each item, and edit only what is missing.", so that Loid doesn't implement it twice |
| `blocked` | Only with different input. With a corrected `workdir`, leave out `review_base`, `withheld_id`, `prior_tree` and `prior_findings`: they describe the other directory. If the result's `tree` is empty, start a new launch as after a stopped run, and put the open findings in `plan`. Edits Loid made in a wrong directory stay there: tell the user and let them decide |
| stopped or errored | See below |

**Moving up a profile.** Pass the new `profile`, and work out `panel` and `codex` again for it: `panel` from the state
file, and `codex` true if `codex.available` is true. A `fast` run that continues as `standard` must not keep an empty
panel.

## After a run that stopped or errored

There is no result, so nothing in the table above exists. Loid may have edited files that nobody reviewed. Don't
discard them, and don't report them as reviewed.

Ask the user before you continue, then choose:

- **Nothing changed in the workdir since the run ended:** resume it by launching with the same `name` and `args` and
  `resumeFromRunId: "<runId from the launch>"`. Finished agents return their saved results. This works only in the
  same session, and only after the run's agents have exited.
- **Files changed since, or there is nothing to resume:** start a new launch. Set `start_round` to the last fix round
  the run showed, or leave it out if you don't know, and pass `prior_findings: []`. That tells the workflow that it
  continues earlier work, so it reviews everything since the branch left the default branch. Without it, the
  unreviewed edits would count as the starting point and be skipped. Tell the user that the review may cover
  commits from before this run.
