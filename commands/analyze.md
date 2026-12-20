---
description: "[DEPRECATED, use AgentsView] Load Claude Code transcripts into a local database and report on subagent behaviour"
disable-model-invocation: true
argument-hint: "[load (--all-sessions | --session <id>) | report [--session <id>] | sessions | sql <query> | retention (--days <n> | --all)]"
---

# Analyze Command (deprecated)

A later release removes this command, because AgentsView covers the same ground: session search, tool usage, tokens
and cost, for every project. Start by telling the user in one line that `/analyze` is deprecated and that AgentsView
replaces it: with the `agentsview` CLI installed, ask about past sessions in plain words, or open its web view. Then
run what they asked for. The request is in the `<request>` block at the end of this file.

The database holds only what `load` reads from transcripts on disk. Nothing is recorded while Claude Code runs, so
load again to see newer sessions. The data stays in that file on this machine, with one exception: `export` sends it to
the targets in `.claude/observability.json`, which can be a server. Run `export` only when the user asks for it, and say
where the data goes.

## Run it

Without a request, load every session and show the report:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/analyze.sh" load --all-sessions --redact
bash "${CLAUDE_PLUGIN_ROOT}/scripts/analyze.sh" report
```

Otherwise run the subcommand that the request names:

| Subcommand | What it does |
|---|---|
| `load --all-sessions` or `load --session <id>` | Read transcripts into the database. `--redact` masks known formats of keys and tokens, and values next to names such as `password`, in all the text it stores. Add it unless the user asks for raw text. It can't recognise every secret, so treat the database, reports and exports as sensitive. `--transcripts-dir <path>` and `--stats` are optional |
| `report [--session <id>]` | Print the report and write `.claude/observability/report.md` |
| `sessions` | List the loaded sessions |
| `sql <query>` | Query the database, see below |
| `retention --days <n>` or `retention --all` | Delete old events, or all of them. This can't be undone, so run it only when the user asks |
| `label`, `export` | See `analyze.sh label --help` and `analyze.sh export --help` |

`--db <path>` goes before the subcommand. The default is `.claude/observability/events.db`, which git ignores.

A query is the user's text, not shell code: pass it through a quoted heredoc, because in double quotes its backticks
or `$(...)` would run. Use a different terminator if the query contains this one.

```bash
IFS= read -r -d '' QUERY <<'ANALYZE_SQL_END_2e70' || true
SELECT tool_name, COUNT(*) AS n FROM events WHERE tool_name IS NOT NULL GROUP BY tool_name ORDER BY n DESC LIMIT 20
ANALYZE_SQL_END_2e70
bash "${CLAUDE_PLUGIN_ROOT}/scripts/analyze.sh" sql "$QUERY"
```

Useful views: `v_tool_usage_by_agent`, `v_tokens_by_agent`, `v_subagent_dispatch`, `v_iteration_rate`,
`v_rejection_rate`, `v_session_summary`.

## Read the report with care

Its "Improvement Opportunities" are simple thresholds, not findings.

Versions up to 1.14 also recorded tool calls live, and some secrets got past the redaction. If
`.claude/observability/events.db` exists from that time, tell the user, and recommend deleting `events.db*` and
`events.jsonl` there. `retention --all` isn't enough, because it leaves other tables and the JSONL file. Delete them
only if the user agrees.

<request>
$ARGUMENTS
</request>
