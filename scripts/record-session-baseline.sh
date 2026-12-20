#!/bin/bash
set -uo pipefail
# SessionStart hook: remember which commits already existed, so the Stop hook
# can tell new commits from old ones (hooks/scripts/verify-completion.sh).
# Silent, and never fails the session.
#
# File: $CLAUDE_PLUGIN_DATA/session-baselines/<session_id>-<hash of project dir>
#   line 1   HEAD at session start, or "none" without commits or without a repo
#   line 2+  every local and remote-tracking branch tip, so entering an older
#            branch or worktree later doesn't make its commits look new
# It is kept outside the project, so opening a directory adds nothing to it and
# a session that starts before `git init` still has a record.

command -v jq &>/dev/null || exit 0
[ -n "${CLAUDE_PLUGIN_DATA:-}" ] || exit 0
session_id=$(jq -r '.session_id // ""' 2>/dev/null | tr -cd 'A-Za-z0-9_-')
[ -n "$session_id" ] || exit 0

project_dir="${CLAUDE_PROJECT_DIR:-$(pwd)}"
cd "$project_dir" 2>/dev/null || exit 0
key=$(printf '%s' "$project_dir" | git hash-object --stdin 2>/dev/null) || exit 0
dir="$CLAUDE_PLUGIN_DATA/session-baselines"
mkdir -p "$dir" 2>/dev/null || exit 0
file="$dir/$session_id-$key"

# Resume and compaction fire SessionStart again with the same id. Keep the
# first record, or commits made before that point would go unverified.
if [ -f "$file" ]; then
  touch "$file" 2>/dev/null
  exit 0
fi

tmp=$(mktemp "$file.XXXXXX" 2>/dev/null) || exit 0
{
  git rev-parse --verify -q HEAD 2>/dev/null || echo none
  git for-each-ref --format='%(objectname)' refs/heads refs/remotes 2>/dev/null
} > "$tmp" 2>/dev/null
mv -f "$tmp" "$file" 2>/dev/null || rm -f "$tmp"

find "$dir" -type f -mtime +30 -exec rm -f {} + 2>/dev/null
exit 0
