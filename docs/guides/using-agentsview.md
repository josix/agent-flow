# Using AgentsView Session-History Search

With the `agentsview` CLI installed, Riko, Senku and Lawliet can search your past coding sessions to see how similar work was done before. The MCP server is part of Agent Flow, so there is nothing to register. Without the CLI, everything else works as usual.

## Set up

1. Install the `agentsview` CLI, following that project's instructions, and make sure it is on your `PATH`.
2. Reconnect with `/mcp`, or start a new Claude Code session.

The server starts the AgentsView archive on first use.

## What agents can do with it

Five read-only tools are granted to Riko, Senku and Lawliet. Their names start with `mcp__plugin_agent-flow_agentsview__`:

| Tool | Purpose |
|---|---|
| `search_content` | Search messages and tool output in all sessions |
| `search_sessions` | Find sessions by keyword, project and date |
| `list_sessions` | Browse recent sessions |
| `get_session_overview` | Decide whether one session is relevant |
| `get_messages` | Read a few messages around a match |

Agents treat a past session as precedent, not as a rule, and report its ID with a short takeaway. The guidance is in `skills/agentsview-usage/SKILL.md`. The main session can use the server's other tools too, for example for token usage, which is why AgentsView replaces [`/analyze`](using-analyze.md).

## Turn it off

Set `AGENT_FLOW_NO_AGENTSVIEW` to any non-empty value before you start Claude Code:

```bash
AGENT_FLOW_NO_AGENTSVIEW=1 claude
```

## If the server shows as failed

When the CLI is missing or you opted out, the launcher ends without starting a server, and Claude Code lists `agentsview` as failed in `/mcp`. That is expected and affects nothing else. After installing the CLI, reconnect with `/mcp`.

At the start of each `/orchestrate` run, the state file records whether the CLI was found (`agentsview.available`). If it wasn't, agents aren't told about the tools.

## Related documentation

- [Agents Reference](../reference/agents.md): tools per agent
- [Using Code Retrieval](using-retrieval.md): search the code instead of past sessions
