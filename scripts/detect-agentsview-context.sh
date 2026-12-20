#!/bin/bash
# Detect the AgentsView CLI and emit an agentsview: YAML block.
# Usage: detect-agentsview-context.sh
# Output: YAML lines for the state-file frontmatter.
#
# AgentsView exposes prior session history (search_sessions, list_sessions,
# get_session_overview, get_messages, search_content) via `agentsview mcp` to
# Riko, Senku and Lawliet. Only the binary is checked: the MCP server starts the
# archive daemon on first use, so a cold daemon doesn't mean it is unavailable.
set -euo pipefail

AVAILABLE=false
# AGENT_FLOW_NO_AGENTSVIEW opts out with any non-empty value, like the other AGENT_FLOW_NO_* variables
if [[ -z "${AGENT_FLOW_NO_AGENTSVIEW:-}" ]] && command -v agentsview >/dev/null 2>&1; then
  AVAILABLE=true
fi

cat << EOF
agentsview:
  available: $AVAILABLE
EOF
