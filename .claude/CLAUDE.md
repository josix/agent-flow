# agent-flow — development guide

This repo is the source of the agent-flow Claude Code plugin. You are usually
working **on** the plugin here, not running it. (`AGENTS.md` at the repo root is Codex's review
checklist for this repo — not instructions for you.)

## Layout

- `agents/*.md` — the seven personas (Riko, Senku, Loid, Lawliet, Panelist, Alphonse, Speedwagon); frontmatter sets model, effort, tools, skills. Binding rules go in the agent body, not in a skill
- `commands/*.md` — `/orchestrate`, `/deep-dive`, `/explain`, deprecated `/analyze`
- `workflows/implement-review-verify.js` — `/orchestrate` Phases 3–5 (round cap, parallel review, votes, evidence rules, run status). It is the only full implementation; the command keeps a short fallback
- `workflows/explore-converge.js` — swarm exploration for audits and wide changes: rounds until one confirms nothing new
- `skills/*/SKILL.md` + `references/` — seven knowledge skills; detail that only one branch needs lives in `references/`
- `hooks/hooks.json` + `hooks/scripts/` — refine-prompt-gate (UserPromptSubmit), validate-changes (PreToolUse), verify-completion (Stop). SessionStart runs `scripts/record-session-baseline.sh`
- `scripts/` — state init/update, `workdir-probe.sh` (the one diff and the fingerprints), Codex dispatch, report compilers, explain assembler and lint (`lib/`), gitignore management, analyze, tests
- `evals/` — model evals for Alphonse's and Lawliet's verdicts; `evals/README.md` has the command and the cost. CI doesn't run them
- `evals/bench/` — panel against Lawliet alone, ten cases with seeded bugs. `scripts/test-bench.sh` checks the cases for free; a run costs money
- `templates/` — the Codex rubric (`codex/review-rubric.md`) and the explain page (`explain/`)
- `.claude-plugin/plugin.json` (incl. `mcpServers`: agentsview) and `marketplace.json`; `docs/` + `mkdocs.yml` is the site. `docs/slides/` is retired and not published

## Checks to run before committing

```bash
bash scripts/validate-plugin.sh          # structure, contracts across files, every test suite
claude plugin validate --strict .claude-plugin/plugin.json && claude plugin validate --strict .
uvx --with-requirements .github/docs-requirements.txt mkdocs build --strict -q -d "$(mktemp -d)"
```

`validate-plugin.sh --static` skips the suites, `--strict` also fails on skipped ones, as CI does. It finds suites by
name: `scripts/test-*.sh`, `hooks/scripts/test-*.sh`, `scripts/test-*.js`, `scripts/model-check-*.js`, `scripts/*/test_*.py`.
Run a single one directly while you work, for example `node scripts/test-implement-review-verify.js`.

Changing an agent's prompt or model? Run `evals/` before and after. It calls models on the user's account, so ask first.

Use `uvx` for Python CLI tools rather than `pip install`.

## Conventions

- **Keep contracts in sync.** A rule can live in an agent file, a command, the workflow script, a skill reference and `docs/`. When you change one (a verdict, a status, a phase rule, a hook's output), grep for the others and update them in the same change. The validator compares the verdict and status names; it can't compare meaning.
- **One source in `docs/`.** Tables of agents, tools, skills, options and environment variables are in `docs/reference/`. Link to them instead of copying.
- **Workflow behavior changes need a scenario** in `scripts/test-implement-review-verify.js`, and `scripts/model-check-workflow.js` must still pass (`scripts/test-explore-converge.js` for the exploration workflow). Workflow scripts can't use `Date.now()`, `Math.random()`, argless `new Date()`, or `import()`, and `export const meta` must stay a pure literal.
- **No evidence is not a pass.** A missing reviewer, tool or result must show up in the status, `review_degraded` or `caveats`.
- **User and agent text never goes into shell code.** Pass it through a quoted heredoc (`<<'END'`) or a file; inside double quotes an apostrophe breaks the command, and backticks or `$(...)` run. Shell variables don't survive to the next Bash call. Read options only at the start of a command's text.
- **Codex stays opt-in**, and only the dispatch helper calls the CLI. Don't loosen the secret-name filter in `workdir-probe.sh` to match `validate-changes.sh`, which allows example and source files on purpose.
- **Hook output:** PreToolUse denies via `hookSpecificOutput.permissionDecision: "deny"` (never `continue: false`); Stop hooks stay silent unless blocking (two exceptions, both a `{systemMessage}` notice: `.claude/skip-test-verification` exists, or the checks ran out of time); stdout must be a single JSON object, so tool output goes to stderr.
- **Shell:** scripts must run on macOS `/bin/bash` 3.2 and BSD tools as well as on Linux — guard empty arrays under `set -u`, avoid `mapfile`, GNU-only flags, and `sed -i` without `''`.
- **Prompts for agents:** state the rule and why it matters rather than using all-caps `NEVER`/`MUST`; keep self-checks to the few mistakes a role actually makes; keep parse-critical output formats (verdict lines, `<escalation>` blocks, `file:line` findings) unchanged unless every consumer is updated. No relative links in agent files.
- **State files:** readers must accept files from older versions, with extra keys or without new ones. `available:` stays the first key of its block.
- **Versioning:** `scripts/bump-version.sh --minor|--patch` updates `plugin.json`, `marketplace.json`, `docs/index.md`, and `CHANGELOG.md`; curate the generated changelog section rather than keeping the raw commit dump.

## Working in auto mode

agent-flow is often installed as a plugin in the same session you're editing it from, so its own hooks and agents govern the session. Auto mode may block edits to `hooks/hooks.json`, `agents/`, or `commands/` as self-modification — ask the user to allow those paths instead of working around the block. The installed copy lives in `~/.claude/plugins/cache/`; changes here take effect only after a version bump and reinstall.
