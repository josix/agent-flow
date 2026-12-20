# Using Codex Co-Review

Codex can review an `/orchestrate` change as a second model from another provider. It is off by default, because it sends your diff and your request to OpenAI. The [review panel](using-orchestrate.md#review-panel) is the default second opinion and stays within Claude Code.

## Turn it on

1. Install the CLI: `brew install --cask codex` on macOS, or `npm i -g @openai/codex`.
2. Log in with your ChatGPT account: `codex login`.
3. Opt in, for one run or for a session:

   ```
   /orchestrate --codex Add rate limiting to the login route
   ```

   ```bash
   AGENT_FLOW_CODEX=1 claude
   ```

`--codex` counts only when you type it, before the task text. If Claude starts `/orchestrate` because you asked for it in words, it leaves the option out, even if you mentioned Codex. Installing and logging in alone never enables Codex.

`AGENT_FLOW_CODEX` counts only when it comes from your own environment. If a settings file in the project's `.claude/` sets it, `settings.local.json` included, it is ignored and the reason is shown, because a repository must not decide that your code goes to another provider. A typed `--codex` works in every project.

The first status line of every run says whether Codex is on. Codex reviews in the normal rounds but takes no part in a [fresh re-review](using-orchestrate.md#fresh-re-review) pass, because each call would send your code out again.

`AGENT_FLOW_NO_CODEX`, set to any non-empty value before Claude Code starts, turns Codex off even when `--codex` is given.

## What leaves your machine

Each review sends one prompt to OpenAI through your Codex login. It contains:

- the review rubric that ships with the plugin
- your task text and the intent derived from it (goal, constraints, assumptions)
- the diff of the change, including new files. After a fix round, that is only the diff of the fix

Task, intent and diff are marked as data in the prompt, so that text in your code isn't taken for an instruction.

Codex runs in a read-only sandbox in the target directory. It can open other files there for context, and what it reads can also reach OpenAI. **Only its rubric limits which files it opens.** Nothing in Agent Flow enforces that limit or checks what it read.

### What is withheld

Files with secret-like names are left out of the diff, whether or not Git tracks them and in any letter case. Only their number is reported. Examples:

- `.env` and its variants, `.npmrc`, `.netrc`, `.pgpass`
- `*.pem`, `*.key`, `*.p12`, `*.jks` and SSH private keys
- files named like `credentials` or `secrets`, `*.tfvars`, `*.tfstate`, `kubeconfig`
- data files, and files without an extension, inside a directory called `secrets` or `credentials`, such as `secrets/db_password.txt` or `credentials/gcp`

Source code in those directories, such as `src/secrets/rotate.ts`, is reviewed and sent like any other code.

The full list is at the top of `scripts/workdir-probe.sh`.

In addition, nothing is sent if the task, the intent or the diff contains text in a well-known secret format, such as a private key or an AWS, GitHub or Slack token. The review is then skipped as `secret_suspected`, and the helper's error names the kind of secret and the line.

This protects against accidents, not against every leak:

- A plain password in an ordinary file, such as `config.py` or a source file in `secrets/`, isn't recognised and is sent. The same goes for any other secret without a well-known format.
- The sandbox doesn't stop Codex from reading withheld files, or any other file with a secret in it. The rubric tells it not to.

Don't enable Codex in a repository with regulated data, secrets in source files, or code that your organisation doesn't allow to leave.

## When it runs

In `standard` and `thorough` runs, at the same time as the other reviewers. The `fast` profile skips it, and the report then says "requested, not run". It also doesn't run outside a Git repository or in the [reduced mode without the workflow](using-orchestrate.md#without-the-workflow).

Every review counts against your ChatGPT plan. The cost grows with the size of the diff.

## What its findings do

Only findings with a `file:line` count. The severity of the finding decides, not the verdict above it.

| Run | Effect of an ERROR or WARNING |
|---|---|
| With a review panel | It goes to the vote like any other finding. Codex has no vote |
| With `--review-panel none` | It goes to Loid, like a finding from Lawliet |

INFO findings are advisory.

### When only Codex objects

Without a panel, Codex may repeat the same findings while nobody else objects. Another round wouldn't settle that, so the run stops as `capped`. If all checks passed and only Codex findings are open, you are asked once:

- **Accept as is.** The run is done with caveats, and the findings are listed as dismissed by you.
- **Fix them.** One more round runs.
- **Leave them open.** The run is reported as not done. This is the default if you don't answer.

## If Codex doesn't run

A failed, timed-out or unreadable Codex review never blocks a run and never counts as approval. The report lists it under degraded reviews, so the result is "done with caveats" at best.

| What you see | Cause |
|---|---|
| `unavailable` | Not enabled, not installed, or not logged in |
| `timeout` | The review took longer than `AGENT_FLOW_CODEX_TIMEOUT` |
| `error` | The CLI failed, for example because the login expired |
| `secret_suspected` | The task, intent or diff contains what looks like a secret, so nothing was sent |
| `diff_unavailable` | The diff is missing, or isn't a complete file written by the probe |
| unusable verdict | The reply didn't start with a verdict |

To see whether Codex would be available:

```bash
bash <plugin-root>/scripts/detect-codex-context.sh --requested
```

It prints `available: true`, or `available: false` with the reason. Run it from a clone of this repository, or use the installed copy under `~/.claude/plugins/cache/`.

## Settings

The environment variables, including the model, the timeout and the size limits, are listed in the [Commands Reference](../reference/commands.md#environment-variables).

Some details that matter when you change them:

- **Model.** `AGENT_FLOW_CODEX_MODEL` wins over the top-level `model` in `~/.codex/config.toml`. The rest of that file is ignored.
- **Timeout.** It needs `timeout` or `gtimeout` (on macOS: `brew install coreutils`). Without either, the run isn't limited. Values above about 540 seconds also need a higher `BASH_MAX_TIMEOUT_MS`; otherwise the timeout is shortened to fit.
- **Large diffs.** Added files above the file limit are listed by name. A diff above the total limit is replaced by a file list, and Codex reads the files itself. Both limits apply to all reviewers, not only to Codex.

## Your own review rules

Codex reads an `AGENTS.md` in your repository, and those rules apply on top of the rubric in `templates/codex/review-rubric.md`. The rubric tells Codex that they can't change the output format or the rule about secrets.

Claude Code may also load `AGENTS.md` as its instructions when the project has no `CLAUDE.md`. If your `AGENTS.md` is written for a reviewer, keep a `CLAUDE.md` next to it.

## Related documentation

- [Using Orchestrate](using-orchestrate.md): profiles, results and the panel
- [Design Decisions](../architecture/design-decisions.md): ADR-012, ADR-014 and ADR-016
