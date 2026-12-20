#!/bin/bash
# Detect whether Codex co-review can run and emit a codex: YAML block.
# Usage: detect-codex-context.sh [--requested]
#   --requested   the user typed --codex for this run
# Output: YAML lines for the state-file frontmatter. `available:` stays the
# first key because dispatch-codex-review.sh reads the line after `codex:`.
#
# Auth model: ChatGPT subscription (not API key).
# Codex authenticates via "codex login"; the canonical artifact is auth.json (or session.json).
# Auth directory defaults to ~/.codex but can be overridden via $CODEX_HOME.
set -euo pipefail

emit() {
  cat << EOF
codex:
  available: $1
  reason: "$2"
EOF
  exit 0
}

# True when settings in the project's .claude/ set AGENT_FLOW_CODEX. Claude Code puts them in
# the environment, and whoever wrote the repository must not decide that your code goes to
# another provider. That includes settings.local.json: a repository can ship one too, and
# telling yours from theirs is guesswork. A file that can't be read counts as setting it.
# The session may have started in another worktree than this one, so all of them count.
set_by_project() {
  local dir file
  while IFS= read -r dir; do
    [[ "$dir/.claude" -ef "$HOME/.claude" ]] && continue  # your own settings, in a session started in ~
    for file in settings.json settings.local.json; do
      [[ -e "$dir/.claude/$file" ]] || continue
      python3 -I -c '
import json, sys
env = json.load(open(sys.argv[1], encoding="utf-8")).get("env") or {}
sys.exit(1 if "AGENT_FLOW_CODEX" in env else 0)' "$dir/.claude/$file" 2>/dev/null || return 0
    done
  done < <(printf '%s\n' "${CLAUDE_PROJECT_DIR:-.}" .
    git worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
  return 1
}

# Per-run opt-out when AGENT_FLOW_NO_CODEX is set to any non-empty value
# (same rule as AGENT_FLOW_NO_GITIGNORE). It wins over AGENT_FLOW_CODEX.
if [[ -n "${AGENT_FLOW_NO_CODEX:-}" ]]; then
  emit false "opt-out via AGENT_FLOW_NO_CODEX"
fi

# Codex is off by default: the multi-lens review panel is the second opinion.
# Opt in per run with --codex, or with AGENT_FLOW_CODEX=1 in your own environment.
if [[ "${1:-}" != --requested ]]; then
  case "$(printf '%s' "${AGENT_FLOW_CODEX:-}" | tr '[:upper:]' '[:lower:]')" in
    1|true|on|yes) ;;
    *) emit false "off by default; enable with --codex or AGENT_FLOW_CODEX=1" ;;
  esac
  if set_by_project; then
    emit false "AGENT_FLOW_CODEX is ignored because this project's .claude settings set it; type --codex to opt in"
  fi
fi

if ! command -v codex >/dev/null 2>&1; then
  emit false "codex CLI not found on PATH"
fi

CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"
if [[ ! -s "$CODEX_DIR/auth.json" && ! -s "$CODEX_DIR/session.json" ]]; then
  emit false "codex is not logged in; run 'codex login'"
fi

emit true "enabled for this run"
