# Failure Handling

Read by `/orchestrate` when a run returns anything but a clean `complete`.

## What to do with each workflow status

| Status | Meaning |
|---|---|
| `complete` | Every configured check passed on the reviewed files, nothing is open, and the fresh re-review found nothing new (1 clean pass in `standard`, 2 in a row in `thorough`) |
| `capped` | Blocking findings remain and no fix round is left |
| `unverified` | Nothing to fix, but the checks don't prove that the change works; `gap` says why |
| `escalation` | Loid found that the code contradicts an assumption the plan depends on |
| `blocked` | The run couldn't proceed |

The next step for each is only in the command, in its table "What came back?". This file helps to explain a result and
to judge a failed check.

## Why a run is `unverified`

| `gap` | What it means | What helps |
|---|---|---|
| `environment_blocked` | The environment stopped a check | Give the user the exact error line and what would fix it |
| `tool_missing` | A configured tool isn't installed | Name the tool; the user installs it |
| `preexisting_failures` | The only failures were there before this change | Name them. Fixing them is a separate task unless the user wants it now |
| `no_evidence` | No usable result, even after one retry, or the reviewed files changed after the review | Say what was missing, for example that the checks ran in another directory. If `reason` names reviewed files that the checks rewrite, such as `junit.xml`, the user ignores them in git or removes them |
| `no_review` | Lawliet didn't show that he read the diff under review, even when asked again | The checks passed but nobody vouches for the code. Relaunch once, or name it and let the user review the diff |
| `no_fresh_review` | A fresh reviewer gave no valid answer in the fresh re-review, even when asked again | The checks passed and the review was clean, but the second reading is missing. One relaunch is fine, or name it and let the user review the diff |
| `objection` | Lawliet returned NEEDS_CHANGES without a finding. One of his checks seemed to explain it, but that check is fine now | Quote his words from `reason` and let the user decide: they name a problem that nobody has answered |
| `nothing_configured` | The project has no check to run | Say so, and describe how the change could be checked by hand |

The change may well be fine. Say what is known, what isn't, and the one command that would settle it.

## Environment or defect?

Report an environment block only when the environment alone causes the failure and the change didn't introduce it: a
wrong interpreter version, a service that can't be reached, a dependency provisioned outside the repository. Cite the
command and the exact error line, for example `requires-python >=3.10` while `python --version` prints 3.9.

A module that the change should have added or declared is a defect, and so is an error you can't tie to the
environment. When in doubt, call it `failed`: a wrong "environment" hides a bug, while a wrong "failed" costs one fix
round.

## Pre-existing failures

Claim this only after seeing the same failure on the code before the change. Extract that version to a temporary
directory (`git archive <base> | tar -x -C <dir>`) instead of stashing or switching branches: other agents read the
same files, and stashes are shared between worktrees.

That copy has no installed dependencies and no withheld files such as `.env`, so a check can fail there for other
reasons. The failure is pre-existing only if both show the same error message. If more commands fail than old failures
are listed, at least one failure is new.

## Flaky tests

Rerun the test a few times and report how often it passed. A test that sometimes fails is `failed`: the pass rate
tells Loid or the user where to look, but it isn't a pass. Don't rerun until it is green.

The workflow treats it the same way: when a fix round changes no file, a failed check stays open even if it passes now. Files
that the checks write, such as a test report, don't count as a change. After such a round the run stops as `capped`, because
asking Loid for the same thing again wouldn't help.

## Exposed secrets

If a secret turns up in the change, stop and tell the user at once. It must be rotated, because removing it from the
file doesn't remove it from history or from anyone who has read it. Name the file, never the value.
