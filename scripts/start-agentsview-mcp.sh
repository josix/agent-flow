#!/bin/bash
# Launcher for the AgentsView MCP server.
# Resolves the CLI from PATH so the plugin.json mcpServers entry works for any user.
#
# When the CLI is missing or opted out, this exits 0 without starting a server.
# Claude Code then lists agentsview as failed; nothing else is affected. It may
# keep that result for a while, so after installing the CLI, reconnect with /mcp.
set -euo pipefail

if [[ -n "${AGENT_FLOW_NO_AGENTSVIEW:-}" ]]; then
  echo "info: AGENT_FLOW_NO_AGENTSVIEW is set, so the AgentsView MCP server was not started" >&2
  exit 0
fi

if ! command -v agentsview >/dev/null 2>&1; then
  echo "info: the agentsview CLI is not on PATH, so its MCP server was not started." >&2
  echo "      Install it (see docs/guides/using-agentsview.md), then reconnect with /mcp." >&2
  exit 0
fi

exec agentsview mcp
