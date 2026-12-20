---
name: verification-gates
user-invocable: false
description: What counts as verified in agent-flow - the check statuses, Alphonse's verdicts, and what to do with each result of an /orchestrate run. Use when interpreting verification results, a missing tool or a blocked environment, or deciding whether work may be called done.
---

# Verification Gates

A change is done when the project's own checks passed on that change, in the directory where it was made.
"Nothing failed" isn't enough: a check that never ran also reports no failures.

## The gates

| Gate | Question | Run by, in `/orchestrate` |
|---|---|---|
| tests | Does the full suite pass? | Alphonse |
| build | Does it build? | Alphonse |
| types | Does the type check pass? | Lawliet |
| lint | Does the linter pass? | Lawliet |

Alphonse runs all four when he works alone. Loid runs only targeted checks while implementing, and they don't
replace the gates. How to find the commands: [project detection](references/project-detection.md).

## Status of a check

| Status | Meaning | Effect |
|---|---|---|
| `passed` | Ran and exited 0; for tests, at least one test ran | counts |
| `failed` | Ran and found a problem | blocks; Loid fixes it |
| `not_configured` | The project has no such check | no effect, but a project without tests is named as a caveat |
| `tool_missing` | The project configures it, but the tool isn't installed | not verified |
| `env_blocked` | The environment stops it, shown by the command and its exact error line | not verified |
| `not_run` | It wasn't run | not verified |
| `covered` | Another agent runs it in the same round | that agent's result counts |

A pass needs evidence: the command, its exit code, and proof that it ran in the target directory on the reviewed
files.

## Alphonse's verdict

`### Overall:` is one of:

- **VERIFIED**: at least one check ran, and everything he ran passed. Checks the project doesn't have don't count
  against it.
- **FAILED**: at least one check failed.
- **ENVIRONMENT_BLOCKED**: nothing failed, but the environment stopped a check.
- **NOT_VERIFIED**: anything else, such as a missing tool, or a project without any check.

Only VERIFIED is a pass. When you match the verdict in text, compare the whole word, because `NOT_VERIFIED` contains
`VERIFIED`. In the workflow the checks decide; the verdict can make the result worse, never better. FAILED without a
failed check doesn't say which result is wrong, so none of his passes counts until he runs them again.

## Result of a run

`workflows/implement-review-verify.js` returns `complete`, `capped`, `unverified`, `escalation` or `blocked`. Only
`complete` may be reported as verified, and only when the re-check in Phase 6 passed too. A `complete` run also had its
fresh re-review: new reviewers read the whole change, and 1 pass in `standard` or 2 in a row in `thorough` found nothing new. The next step for each status
is in the `/orchestrate` command; [failure handling](references/failure-handling.md) explains the `unverified` ones.

## Skipping a gate

Skip one only when the user asks for it. Name the skipped check and the reason in the first line of the report. A
run that skipped a gate is "done with caveats" at best.

## References

- [Project detection](references/project-detection.md): finding a project's checks; missing tools
- [Failure handling](references/failure-handling.md): why a run is unverified, environment triage, flaky and pre-existing failures
- [Review panel](references/review-panel.md): lenses, cross-examination and votes
- [Codex co-review](references/codex-co-review.md): the opt-in second model
- [Intent ledger](references/intent-ledger.md): the closing block of a run
