# Hooks Reference

Agent Flow registers four hooks in `hooks/hooks.json`. They need `jq`; without it they do nothing.

| Event | Script | What it does |
|---|---|---|
| [UserPromptSubmit](#userpromptsubmit) | `hooks/scripts/refine-prompt-gate.sh` | Suggests clarifying a vague request |
| [PreToolUse](#pretooluse) | `hooks/scripts/validate-changes.sh` | Refuses writes to sensitive files and system paths |
| [SessionStart](#sessionstart) | `scripts/record-session-baseline.sh` | Records which commits already exist |
| [Stop](#stop) | `hooks/scripts/verify-completion.sh` | Runs tests and type checks before Claude finishes |

Hooks apply in every session where the plugin is active, not only during `/orchestrate`.

## UserPromptSubmit

A fixed script, not a model call. It never blocks. When a short, one-line prompt begins by asking for a code change ("fix ...", "please add ...") but names no file, path, identifier or quoted text, it adds a note for Claude: state the assumption and go on, or ask one question if the possible readings lead to different work.

It stays silent for questions and explanations, for notifications, for follow-ups such as "fix it", for prompts about pull requests, issues, tests or builds, for anything longer than 20 words, and while an `/orchestrate` run of the last 24 hours is active.

## PreToolUse

Runs before Write, Edit and NotebookEdit, and refuses the single tool call when the target is:

| Target | Patterns, in any letter case |
|---|---|
| A path with a `..` segment | |
| A sensitive file | `.env`, `.env.*`, `*.env`, `.envrc`, `*.pem`, `*.key`, `*.p12`, `*.pfx`, `id_rsa*`, `id_ed25519*`, `authorized_keys`, `.netrc`, `credentials`, `credentials.*`, `*.credentials`, `secrets.*`, `*.secret`, `*.secrets`, `service-account.json`, `service_account.json` |
| Git settings that can run commands | `config`, `config.worktree` and `hooks/` inside `.git/`, including those of submodules and worktrees |
| A system path | `/etc`, `/usr`, `/bin`, `/sbin`, `/var`, `/root`, `/System`, `/Library` |

Both the path as written and the path after following symlinks are checked.

Allowed although they match:

- Templates: `.env.example`, `.env.sample`, `.env.template`, `.env.dist`, and the same endings for `.env.*`, `credentials.*` and `secrets.*`
- Source files named `credentials.*` or `secrets.*`, such as `credentials.py`
- Temporary directories under `/var/folders` and `/var/tmp`
- Home and data directories that some systems keep under a system path: `/var/home`, `/var/srv`, `/var/mnt`, `/var/opt` and `/usr/home`. On macOS, `/System/Volumes/Data` is read as `/`, so your home is allowed there and `/etc` isn't
- The open project itself when it is under `/usr/src`, `/usr/local/src` or `/var/www`

The hook sees only these three tools. A file written by a Bash command isn't checked.

## SessionStart

Writes the current commit and the tips of all local and remote-tracking branches to `session-baselines/` in the plugin's data directory (`CLAUDE_PLUGIN_DATA`). The Stop hook uses it to tell new commits from old ones. It prints nothing and adds no file to your project. If the directory isn't a Git repository yet, it records that, so commits after a later `git init` count as new. Records older than 30 days are deleted.

## Stop

Runs the project's tests and type checks when Claude is about to finish, and blocks with the last lines of output if they fail. If they take longer than [285 seconds](#limits), it stops them and tells you. It runs no lint and no build.

### When it runs

It does nothing when:

- nothing relevant changed: no uncommitted changes, and no new commits since the session started. Pushing a commit doesn't make it old, and commits you pull count as new. If there is no record of the session start, only uncommitted changes count
- the same state already passed (cached in `.claude/.verify-completion-pass`). The state includes edits inside submodules and nested repositories
- a workflow, subagent or teammate is still running. It runs when they are done. Background shells and monitors don't delay it
- it has already blocked once in this turn

Markdown and reStructuredText files, `docs/` and `.claude/` don't count as changes. Other `*.txt` files do, because files such as `requirements.txt` affect the tests.

Outside a Git repository it can't detect changes, so it runs every time.

If Claude entered a worktree of the same repository, both the project directory and the worktree are checked.

### What it runs

| Project | Tests | Types |
|---|---|---|
| `package.json` | `npm test`, unless the script is npm's placeholder | `tsc --noEmit`, if `tsconfig.json` exists and TypeScript is installed in the project |
| `pyproject.toml` or `setup.py` | `uv run pytest` with a `uv.lock`, else `pytest` if a `tests/` directory exists | `mypy .`, if `mypy.ini` exists and mypy is installed |
| Any other | Only with `.claude/test-command` | None |

A repository with both markers gets both. A Python project that has never had tests passes when pytest collects none. If tests existed at the start of the session or in the last commit, it blocks.

### Settings

These files are read from the `.claude/` directory of the project, also when a worktree is checked:

| File | Effect |
|---|---|
| `.claude/test-command` | The first line that isn't a comment replaces the test command, in any type of project. In a project with both markers it replaces pytest, and `npm test` still runs |
| `.claude/known-test-failures` | Failures that don't block, one full pytest test ID per line, including everything in the brackets of a parametrized test. New failures and errors still block, and so do a broken test collection and a run that didn't finish normally |
| `.claude/skip-test-verification` | Turns the hook off while it exists. The first line is shown as the reason |

!!! warning "The repository controls these files"
    Git doesn't ignore them, so a repository can ship them, and a pull request or an agent can change them. `.claude/test-command` runs as shell code with your permissions whenever the hook fires. `.claude/skip-test-verification` turns the check off, and `.claude/known-test-failures` can hide a real failure. The project's own test scripts run in the same way. Before you work in a repository you don't trust, look at these files, and review changes to them as you would review a build script.

### Limits

**Time.** The tests and type checks of one stop share 285 seconds, including those of an entered worktree. At the limit the hook stops them and shows a notice that the work is not verified. It doesn't block, and it doesn't remember the state as passed, so the next stop tries again. Claude Code itself would end the hook after 300 seconds and drop its output. If your suite takes longer, put a faster command in `.claude/test-command`, for example only the unit tests. A process that a test detaches into its own process group, such as a daemon, isn't stopped.

The hook is separate from the [evidence gate](../concepts/evidence-based-verification.md) of `/orchestrate`. It doesn't read agent reports, and the workflow doesn't read its result. It finishes silently when it finds nothing it can run, so silence doesn't prove that tests passed.

## Hook output

- PreToolUse refuses with `hookSpecificOutput.permissionDecision: "deny"`. `continue: false` would stop the whole session.
- Stop blocks with `{"decision": "block", "reason": ..., "systemMessage": ...}`. It is silent otherwise, with two exceptions, each a `{"systemMessage": ...}` notice that blocks nothing: the bypass file exists, or the checks ran out of time.
- Standard output holds one JSON object or nothing. Tool output goes to standard error.

## Add or test a hook

1. Put the script in `hooks/scripts/`, register it in `hooks/hooks.json`, and quote the path: `bash "${CLAUDE_PLUGIN_ROOT}/hooks/scripts/my-hook.sh"`.
2. Add a `test-*.sh` suite next to it. `scripts/validate-plugin.sh` finds it by name.
3. Try it by hand:

```bash
echo '{"tool_input": {"file_path": "/etc/hosts"}}' | bash hooks/scripts/validate-changes.sh
```

## Removed hooks

The logging hooks (PreToolUse for agents, PostToolUse, SubagentStop, SessionEnd) and the project-detection hook at SessionStart were removed after 1.14. Their database can still be on your disk and may contain secrets: see [Using Analyze](../guides/using-analyze.md#old-databases-may-contain-secrets).
