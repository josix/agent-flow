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
- Whether the review panel finds more than Lawliet alone. The benchmark below measures that.

## Benchmark of the panel

`bench/` has ten small changes: eight with one seeded bug that their own tests miss (two each for correctness, security
and weak tests, one state machine, one ordering) and two sound ones. `bench/bench.py` compares four arms:

| Arm | What counts as found |
|---|---|
| A | What one Lawliet raises |
| B | What Lawliet and the four lenses raise, before the vote |
| C | What is left of B after the vote |
| D | What five separate Lawliets raise together, about as many reviews as B |

A case takes five launches of the workflow, two with the panel and three without, each with `fix_rounds: 0`.

```bash
python3 evals/bench/bench.py check                              # free: the cases themselves are sound
python3 evals/bench/bench.py prepare order-hold --out /tmp/b1   # free: copies of the project
for n in 1 2 3 4 5; do python3 evals/bench/bench.py run $n --out /tmp/b1; done   # calls models on your account
python3 evals/bench/bench.py score --out /tmp/b1                # free: findings, arms and cost
```

- **Don't launch these from a session you are working in.** Claude Code hands every workflow agent that session's user
  messages, git status and CLAUDE.md, so the reviewers would know what is measured. `run` starts a session of its own
  in the copy of the project, and `score` refuses a launch whose transcripts give the benchmark away.
- `run` uses the installed agents and this repository's workflow and scripts. Install the version you want to measure.
- A launch doesn't count when the reviewed tree isn't exactly the patched one, because Loid may have fixed the bug.
- Read the findings before you trust the table. A hit is a citation on the seeded lines, and `--hit FILE:LINE` adds one.

**Decision rule, set before the first run, for all ten cases:**

| Result | Then |
|---|---|
| B finds at least two bugs that A misses in both launches, and at least as many as D | Keep the panel as default |
| D finds as many as B | Different lenses add nothing beyond repetition: use fewer lenses |
| B is no better than A | Make the panel opt-in for `standard` |
| C loses a real bug that B had, or removes no false alarm | Drop the votes or reserve them for `thorough` |

**Measured: all ten cases**, on 2026-12-21 with the agents of version 2.1.0 (Sonnet 5.5 agents, Opus 5.5 session), 50
launches. They cost **$35.66** at list prices, $3.34 to $3.87 per case.

| Arm | Found the seeded bug | False alarms on the two sound cases | Cost of its reviews per launch |
|---|---|---|---|
| A | 39 of 40 launches | 0 in 10 launches | $0.05 |
| B | 16 of 16 | 0 in 4 | $0.16 |
| C | 16 of 16 | 0 in 4 | $0.24 |
| D | 8 of 8 cases | 0 | $0.24 |

- A missed once: in `order-hold` one Lawliet approved, while all four lenses of the same launch found the bug.
- The vote kept every seeded bug and dropped three side findings (a boundary test, a missing check of `batch_size`,
  logging after `send`). It had no false alarm to drop.
- Most other findings of every arm restate the seeded bug: as an intent mismatch, or as the test that should have caught it.

By the rule above: B found no bug that A missed in both launches, so **the panel adds nothing measurable here and the vote
removes no false alarm**. The limit: the cases are small (one or two files, under 60 lines) with one seeded bug each, and
in each the evidence of the bug is in the diff or one file next to it. Large changes, where one reader runs out of
attention, are not measured.

A launch costs about $3.50, but the reviews are a small part of it: in the first case $0.73, against $1.67 for the
launching session and $1.01 for the relay agents of the probe.
