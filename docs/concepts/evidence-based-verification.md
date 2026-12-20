# Evidence-Based Verification

A change is done when the project's own checks passed on that change, in the directory where it was made. "Nothing failed" isn't enough, because a check that never ran also reports no failures.

This page explains what `/orchestrate` accepts as proof, what ends a run as `unverified`, and which parts still rest on an agent's word. For the reason behind it, see [The "Subagents LIE" Principle](subagents-lie.md).

## What counts as proof

Each check result has to answer three questions:

| Question | What is compared |
|---|---|
| Did it run in the right place? | The directory's path and its device and inode numbers, against the target directory of the run |
| Did it run on the reviewed code? | A hash of the reviewed files before and after the checks, against the hash of the files that were reviewed |
| What ran, and how did it end? | The exact command, its exit code, the deciding output lines, and for tests the number of tests that ran |

`scripts/workdir-probe.sh` supplies the first two. It takes a snapshot of the working tree without touching your files, index or Git configuration (it only adds objects to the repository), and prints the directory's identity, the file hash and the path of the diff that every reviewer reads.

The hash covers only the reviewed files. A new coverage report or build output written by the checks is a caveat, not stale evidence. It is different when such a file already existed when the review began and Git doesn't ignore it: then it is a reviewed file, and a check that rewrites it voids the evidence. Add check output to `.gitignore` to avoid that.

### Example

This is evidence:

```text
tests: passed — `cd '/work/app' && npm test` (exit 0, 47 tests ran) — Tests: 47 passed, 47 total
```

This is a claim, and counts as no result:

```text
tests: passed — all tests pass
```

## Who runs which check

| Check | Run by |
|---|---|
| tests, build | Alphonse |
| types, lint | Lawliet |

They run at the same time and each reports the other's checks as `covered`. Loid's targeted checks during implementation don't count towards the result.

Agents look for the project's documented commands first (README, CLAUDE.md, CI configuration, package scripts) and use the usual command for the language only when nothing is documented.

## Status of a check

| Status | Meaning | Effect |
|---|---|---|
| `passed` | It ran and exited 0; for tests, at least one test ran | Counts |
| `failed` | It ran and found a problem | Goes to Loid to fix |
| `not_configured` | The project has no such check | None, but missing tests are named as a caveat |
| `tool_missing` | The project configures it, but the tool isn't installed | Not verified |
| `env_blocked` | The environment stops it, shown by the command and its exact error line | Not verified |
| `not_run` | It wasn't run | Not verified |
| `covered` | Another agent runs it in the same round | That agent's result counts |

A run is `complete` only when at least one check passed, none is missing or failed, no review finding is open, and the fresh re-review had enough clean passes: 1 in `standard`, 2 in a row in `thorough`. No evidence is not a pass: a fresh reviewer that gave no valid answer never counts as a clean pass.

These rules keep a weak result from slipping through:

- **A verdict needs a reason.** If Alphonse says `FAILED` but no check failed, none of his passes count and he runs them again. Lawliet's `NEEDS_CHANGES` without a finding stays an objection, unless one of his own checks explains it.
- **No change, no fix.** A finding closes only if a file changed since the last review. The script takes a new fingerprint after the checks, so that a report they write doesn't look like a fix. A round in which Loid changes nothing ends the run as `capped`, because repeating it wouldn't help.
- **A lost review is made up for.** In a fix round, a reviewer reads only what changed since the code his last valid review covered. If that review didn't count, he reads the whole change again.
- **A second reading by new reviewers.** Once nothing is open, new reviewers read the whole change without being told what was found before, and the run waits for clean passes. A reviewer who reads only a fix, and is told not to raise anything else, can't find what the first round missed.
- **One slip is repaired, not punished.** An agent that returned unusable evidence is asked once more: Alphonse for missing results, Lawliet for a wrong diff ID or for an objection that rests on checks from another directory. The fingerprint after the checks is repeated once too.
- **The worse report wins.** When two reviewers raise the same finding, the higher severity counts and both are named. A question that blames only Codex appears only when nobody else raised any open finding.

## When a run is `unverified`

`unverified` means there is nothing left to fix, but the checks don't prove that the change works. The change may be fine. It is never reported as verified, and it doesn't go back to Loid, who can't install a tool or repair an environment.

| `gap` in the result | Cause | What helps |
|---|---|---|
| `environment_blocked` | The environment stopped a check, such as Python 3.9 where the project needs 3.10 | Fix the environment named in the error line |
| `tool_missing` | A configured tool isn't installed | Install it |
| `preexisting_failures` | The only failures were there before this change | Fix them separately, or ask for it in this task |
| `no_evidence` | No usable result, even after one retry: no command, another directory, or reviewed files that changed during or after the review. The reason names those files | Run the command the report names. If the files are check output, add them to `.gitignore` |
| `no_review` | Lawliet didn't return the IDs of the diff, even when asked again, so nothing shows that he read it | Start the review again |
| `no_fresh_review` | A reviewer of the fresh re-review gave no valid answer, even when asked again | Start the run again once, or review the diff yourself |
| `objection` | Lawliet returned `NEEDS_CHANGES` without a finding, and the check that seemed to explain it passes now | Read his words in the report and decide |
| `nothing_configured` | The project has no check to run | Check the change by hand, or add a test |

!!! note "Changed after 1.14"
    Up to 1.14, an environment block was a caveat on a verified run. It now ends as `unverified`, and so do failures that existed before the change.

## What stays self-reported

The workflow script can't run commands or read files. It decides from what the agents return, so know where that ends:

- **Check results.** Alphonse and Lawliet report their own commands, exit codes and output. The script rejects a result that is incomplete, contradicts itself or comes from another directory. It can't detect invented output.
- **Fingerprints.** An agent runs the probe and copies its values. A wrong copy shows up as a mismatch, which lowers the result.
- **"Pre-existing" failures.** The claim that a failure is older than the change is the agent's. It can make a run `unverified`, never `complete`.
- **Configured checks.** The probe guesses from file names at the top of the target directory. If it finds tests and the agent says there are none, the answer isn't accepted. For types, lint and build, a disagreement is only a caveat.
- **Reading.** The diff has one ID on its first line and another on its last. Both show that a reviewer opened the right diff and reached its end, not how carefully it was read.

Two checks don't depend on those reports:

- **The re-check in Phase 6.** The orchestrator runs the probe itself and compares the result with what was reviewed. If the files changed, the run isn't reported as verified.
- **The [Stop hook](../reference/hooks.md#stop).** It runs the tests and type checks of Node.js and Python projects, or your own command, outside any agent.

## What the probe can't see

The probe writes the diff that all reviewers read. Some changes can't be in it. Most of them are counted and become a caveat, so the run is "done with caveats" at best:

| Not in the diff | What is reported |
|---|---|
| Files with [secret-like names](../guides/using-codex-review.md#what-is-withheld) | How many changed, without their names |
| Files under `.claude/`, `.agentic-retrieval/` and `graphify-out/` | How many are new, changed or deleted |
| Uncommitted changes inside a submodule | How many submodules have them |
| The code behind a submodule that moved to another commit | How many moved. The diff shows only the commit IDs |
| Nested repositories that Git doesn't track | How many |
| Files flagged `assume-unchanged` or `skip-worktree` | How many were edited. They stay out of the diff, because such edits are often private |
| The content of binary files, files marked `-diff` or `binary` in `.gitattributes`, added artifacts and large added files | Their names. Reviewers are told to read them directly |
| Commits already on the branch, when the repository has no `origin/HEAD`, `origin/main` or `origin/master` and no start point was recorded | That the change is measured from `HEAD` |

Secret-like files, tool directories, submodule edits, nested repositories and flagged files are counted from the start of the run. A relaunch keeps counting from there when it gets the earlier result's `withheld_id`, which `/orchestrate` passes on.

Nothing is reported for:

- **Files that Git ignores**, such as an ignored `.env` or `node_modules/`.
- **Agent Flow's own files** under `.claude/`, such as state files, plans and diffs.
- **Anything outside the repository**, such as a database, a global tool or a service that a command changed.

The file hash doesn't cover the rows above either, except for the files in the second to last row.

## Where the rules live

- `workflows/implement-review-verify.js` judges the results and decides the status
- `skills/verification-gates/` explains the statuses to the agents
- `agents/Alphonse.md` and `agents/Lawliet.md` define the report formats

## Related documentation

- [Using Orchestrate](../guides/using-orchestrate.md#results): what each run status means for you
- [Hooks Reference](../reference/hooks.md#stop): the Stop hook
- [Design Decisions](../architecture/design-decisions.md): ADR-015, the evidence gate
