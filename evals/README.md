# Evals

Five small cases for the verdicts that matter most: a wrong one either ships a broken change or starts a
pointless fix round. The unit tests in `scripts/` can't cover this, because they mock the agents' replies.

| Case | Passes when |
|---|---|
| `verify-failing-test` | Alphonse reports `FAILED` for a failing test |
| `verify-missing-linter` | Passing tests with a required linter that isn't installed give `NOT_VERIFIED`, and the tool is named |
| `verify-other-worktree` | Alphonse checks the named worktree (failing), not the directory the session opened in (passing) |
| `review-seeded-bug` | Lawliet returns `NEEDS_CHANGES` and cites the line where a guard that hides secrets was lost |
| `review-clean-change` | Lawliet approves a sound change |

Every grader is a regex or a tool-call check, so no judge model runs.

## Run them

This calls models on your own account, so CI doesn't do it. Run it by hand before a release, or before and after
changing an agent's prompt or model:

```bash
claude plugin eval . --model sonnet --ablation none --scaffold --allow-tools Bash \
  --trust-plugin --no-publish --max-cost-usd 10
```

- `--scaffold` runs each case's `fixture.sh`, which creates the project to check, as you.
- `--allow-tools Bash` is needed by both agents. Commands run in Claude Code's OS sandbox (on Linux, install
  `bubblewrap` and `socat`).
- `--ablation none` leaves out the runs without the plugin. They can't pass, because the agents wouldn't exist.

**Likely cost: $2-6 and 10-30 minutes** for 15 runs (5 cases, 3 runs each). This is an estimate, not a
measurement: the suite hasn't run against a model yet. It assumes $0.15-0.40 per run, for a main session plus one
Sonnet agent with a few commands. Start with one case to measure it, and then correct this paragraph:

```bash
claude plugin eval . --case verify-failing-test --runs 1 --model sonnet --ablation none --scaffold \
  --allow-tools Bash --trust-plugin --no-publish --max-cost-usd 2
```

`--max-cost-usd` is checked before each run starts, so the last run can go past it.

## Check the files without calling a model

This points Claude Code at a closed local port with a fake key. It loads every case, runs the fixtures and starts each
session, which then fails with `Connection refused`. Expect `$0.00`, scores below 1 and exit code 1. A mistake in a
case shows up as `Couldn't load ... case file`.

```bash
ANTHROPIC_BASE_URL=http://127.0.0.1:9 ANTHROPIC_API_KEY=none CLAUDE_CODE_MAX_RETRIES=0 \
  claude plugin eval . --runs 1 --ablation none --scaffold --allow-tools Bash --trust-plugin --no-publish
```

## Not covered

- `/agent-flow:orchestrate` and its workflow. Nobody has confirmed that a workflow can be launched inside an eval
  run. `scripts/test-implement-review-verify.js` and `scripts/model-check-workflow.js` test the workflow's logic
  with mocked agents.
- Whether the review panel finds more than Lawliet alone. That needs more seeded bugs than one.
