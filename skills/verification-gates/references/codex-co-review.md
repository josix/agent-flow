# Codex Co-Review (opt-in)

Read by `/orchestrate` when Codex was requested, or when a run ends `capped` with `codex_only: true`.

Codex is a second model that reviews the same diff as Lawliet and the panel. It is off by default, because it sends
the diff and the intent to another provider. The user turns it on per run by typing `--codex` at the start of the
command, or with `AGENT_FLOW_CODEX=1`. `AGENT_FLOW_NO_CODEX=1` always wins. `AGENT_FLOW_CODEX` is ignored when the
project's own settings set it, because a repository can't opt the user in; a typed `--codex` still works there. Don't
enable it yourself: a flag that you added when you started the command, or took from the conversation, isn't consent.

## How it runs

The workflow runs it through `scripts/dispatch-codex-review.sh`, in a read-only sandbox, when `codex.available` is
`true` in the state file and the profile is `standard` or `thorough`. No agent calls the `codex` CLI directly. Codex
reads the diff prepared by `scripts/workdir-probe.sh`, which leaves out files with secret-like names and reports only
how many there were. The output contract and severity scale are in `templates/codex/review-rubric.md`.

Codex reviews in every normal round but takes no part in a fresh re-review pass: each Codex call sends the code out again, and the pass has Lawliet and the lenses.

Launch arguments: `codex` is true when it should run, and `codex_requested` when the user opted in. When only the
second is true, the report says that a requested review didn't happen.

## What its findings do

| Run | Effect of a cited ERROR or WARNING |
|---|---|
| With a review panel | It goes to the panel's vote like any other finding. Codex has no vote |
| Without a panel (`--review-panel none`) | It blocks and goes to Loid, like Lawliet's, until the round cap |

INFO is advisory. The severity of the finding counts, not the verdict line above it.

A Codex review that didn't run, timed out, or returned a verdict without a usable citation never blocks and never
counts as approval. It appears in `review_degraded`, and so does a requested Codex that the `fast` profile skipped. Name
it as a caveat in the report's first line.

When the note says that the diff looks like it contains a secret, Codex was never sent the diff. Tell the user at once and
name the file if you know it, never the value: they should check the change before they commit or share it.

## When only Codex still objects

Without a panel, the run stops early as `capped` when Codex repeats the same citations and nobody else objects: Loid and
Codex disagree, and another round wouldn't change that. A run can also reach its cap with only Codex findings open. In
both cases `codex_only` is `true`, which also means that the checks passed and that no other reviewer raised the same
finding.

Show the user the findings and ask once, with AskUserQuestion:

- **Accept as is**: done with caveats. List the findings as dismissed by the user, and say that the fresh re-review may not have run: the run ended `capped`, and Codex takes no part in a fresh pass anyway.
- **Fix them**: relaunch with `extra_round: true`, which allows exactly one more round, and with the fields of the
  result listed in [Relaunching the Workflow](workflow-relaunch.md#what-to-pass).
- **Leave them open**: not done, findings listed. This is the default when nobody answers, because silence isn't
  acceptance.
