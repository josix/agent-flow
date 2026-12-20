# Observability Schema Reference

The SQLite database that [`/analyze`](../guides/using-analyze.md) fills. The command is deprecated, and this page goes when it goes.

The database is `.claude/observability/events.db`. `analyze.sh load` fills it from transcripts on disk. `scripts/analyze/schema.sql` and `scripts/analyze/views.sql` are the source for the definitions.

## Tables

### `sessions`

One row per Claude Code session: `session_id`, `started_at`, `ended_at`, `git_branch`, `cwd`, `parent_jsonl_path` (the transcript) and `event_count`.

### `subagents`

One row per subagent.

| Column | Description |
|---|---|
| `agent_id`, `session_id` | The subagent and its session |
| `agent_type` | For example `agent-flow:Loid` |
| `description` | Short description from the dispatch |
| `parent_tool_use_id` | The dispatch call; matches `events.tool_use_id` |
| `spawned_at`, `stopped_at` | Start and end |
| `input_prompt`, `accepted_output` | Full prompt and final reply |
| `model` | Model used |

### `events`

One row per message or tool event.

| Column | Description |
|---|---|
| `event_id`, `parent_uuid` | Message ID and its parent |
| `session_id`, `agent_id`, `agent_type` | Where it belongs. `agent_id` is null for the main session |
| `role` | `user`, `assistant` or `system` |
| `tool_use_id`, `tool_name` | Connects a tool call with its result |
| `tool_input_json`, `tool_result_json` | Input and result as JSON |
| `decision` | Hook decision, if any: `approve`, `block` or `deny` |
| `thinking_text` | Thinking blocks of this event |
| `input_tokens`, `output_tokens`, `cache_read_tokens`, `cache_creation_tokens` | Token counts |
| `model`, `git_branch`, `cwd`, `ts` | Context of the event |
| `is_sidechain` | `1` for subagent events |
| `hook_event` | Set only on rows that the live log of version 1.14 and earlier wrote |

All text is stored as it is, unless you load with `--redact`, which [masks known secret formats](../guides/using-analyze.md#run-it) and can miss others.

### `iterations`

Log entries of `.claude/orchestration.local.md`: `session_id`, `phase`, `iteration_n`, `agent`, `gate_result`, `message` and `ts`. State files written after 1.14 have no iteration number, so `iteration_n` is null for them.

### `labels`

Ratings made with `analyze.sh label`: `label_id`, `session_id`, `event_id`, `agent_id`, `agent_type`, `verdict` (`correct`, `missed`, `extra` or `wrong`), `note` and `ts`.

## Views

Pre-built views are created when the database is initialised. Use them via `bash scripts/analyze.sh sql "SELECT * FROM <view>"`.

| View | Purpose |
|------|---------|
| `v_tool_calls` | One row per tool call. If a live-log row and a transcript row describe the same call, only the transcript row counts. The tool and dispatch views below use it |
| `v_tool_usage_by_agent` | Tool call counts grouped by agent type and tool name |
| `v_skill_invocations` | MCP and Skill tool calls grouped by agent type |
| `v_thinking_by_agent` | Thinking-block event count, total chars, and average chars per agent |
| `v_tokens_by_agent` | Aggregated token usage (input, output, cache) per agent and model |
| `v_subagent_dispatch` | Count of Agent/Task tool calls per session and subagent type |
| `v_iteration_rate` | Dispatches per session averaged across all sessions, per subagent type |
| `v_rejection_rate` | Block, approve, and deny counts per agent from stop-hook decisions |
| `v_session_summary` | One row per session with event count, subagent count, and dispatch count |

## Example Queries

### Which tools does each subagent actually use?

```sql
SELECT agent_type, tool_name, n
FROM v_tool_usage_by_agent
ORDER BY agent_type, n DESC;
```

### Rejection rate per agent

```sql
SELECT agent_type, blocks, approves, denies,
       ROUND(100.0 * blocks / NULLIF(decided, 0), 1) AS block_pct
FROM v_rejection_rate
ORDER BY block_pct DESC;
```

### Sessions that ended in a block decision

```sql
SELECT DISTINCT e.session_id, s.started_at, s.git_branch
FROM events e
JOIN sessions s USING (session_id)
WHERE e.decision = 'block'
  AND e.ts = (SELECT MAX(ts) FROM events WHERE session_id = e.session_id);
```

### Average thinking characters per agent

```sql
SELECT agent_type,
       thinking_events,
       total_chars,
       ROUND(avg_chars) AS avg_chars
FROM v_thinking_by_agent
ORDER BY total_chars DESC;
```

### Token cost breakdown for the last session

```sql
SELECT agent_type, model, input, output, cache_read, cache_creation
FROM v_tokens_by_agent
WHERE EXISTS (
  SELECT 1 FROM events e
  WHERE e.agent_type = v_tokens_by_agent.agent_type
    AND e.session_id = (SELECT session_id FROM sessions ORDER BY started_at DESC LIMIT 1)
)
ORDER BY output DESC;
```

## Related documentation

- [Using Analyze](../guides/using-analyze.md)
