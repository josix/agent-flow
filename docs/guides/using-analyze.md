# Using Analyze (deprecated)

`/agent-flow:analyze` loads Claude Code transcripts into a local SQLite database and reports on agents, tools and tokens. It is deprecated and will be removed in a later release. Use [AgentsView](using-agentsview.md) instead: it covers session search, tool usage and cost for all projects.

## Old databases may contain secrets

Versions up to 1.14 recorded tool calls live in `.claude/observability/events.db`, in every project where the plugin was active. The redaction covered only known key formats, so passwords and other secrets in commands or output could be stored in plain text, in a file that other users of the machine may be able to read. The recording is gone, but the files are still there.

To remove them, close other Claude Code sessions of the project and run this in its root:

```bash
rm -f .claude/observability/events.db .claude/observability/events.db-wal \
      .claude/observability/events.db-shm .claude/observability/events.jsonl
```

Repeat it in each project and worktree where you used the plugin. To find the files:

```bash
find ~ -path '*/.claude/observability/events.*' 2>/dev/null
```

Reports and exports in the same directory can quote the same data, so check them too. If the directory was copied, backed up or shared, rotate the secrets that were in it.

`analyze.sh retention --all` empties the event and agent tables, but it leaves `events.jsonl` and the other tables. Deleting the files is the thorough way.

## Run it

```
/agent-flow:analyze
```

This loads the sessions found on disk, prints a report and writes it to `.claude/observability/report.md`. Nothing is recorded while Claude Code runs, so load again to see newer sessions. Only you can start the command; Claude doesn't run it on its own.

The data stays in a local file unless you run `export`. That subcommand sends the events to the exporters you set up in `.claude/observability.json`, and an MLflow exporter can point to a server.

From a shell, run the script in your project's root. `<plugin-root>` is a clone of this repository or the installed copy under `~/.claude/plugins/cache/`:

```bash
bash <plugin-root>/scripts/analyze.sh load --all-sessions --redact
bash <plugin-root>/scripts/analyze.sh report
```

| Subcommand | What it does |
|---|---|
| `load --all-sessions` or `load --session <id>` | Read transcripts into the database. `--transcripts-dir <path>` and `--stats` are optional |
| `report [--session <id>]` | Write the report |
| `sessions` | List the loaded sessions |
| `sql <query>` | Query the database; see the [schema](../reference/observability-schema.md) |
| `label <session-id>`, `label export` | Rate agent results by hand, and export the ratings |
| `export` | Send events to the exporters in `.claude/observability.json` |
| `retention --days <n>` or `retention --all` | Delete old events. This can't be undone |

`--db <path>` goes before the subcommand.

`--redact` masks known key and token formats (such as AWS, OpenAI, Anthropic, GitHub, GitLab, Slack, Google and Stripe), JSON web tokens, private key blocks, passwords in URLs, and values next to names such as `password`, `secret` or `api_key`. It covers all the text a load stores, prompts and thinking included. It is a best effort: a secret without a known format or name stays as it is, so treat the database, reports and exports as sensitive. The script makes them readable only for your user.

The "Improvement Opportunities" in the report are simple thresholds. Treat them as hints.

## Related documentation

- [Observability Schema](../reference/observability-schema.md): tables and views
- [Using AgentsView](using-agentsview.md): the replacement
