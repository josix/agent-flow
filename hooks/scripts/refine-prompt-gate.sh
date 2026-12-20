#!/bin/bash
set -euo pipefail
# Fail-open hook: every fallible command below is guarded so no branch can
# exit non-zero unhandled under -e. Belt-and-braces ERR trap forces exit 0
# even if some future edit reintroduces an unguarded fallible command.
trap 'exit 0' ERR

# Prompts are fed to grep with <<< rather than `echo | grep -q`: under
# pipefail, grep -q exiting early on a large prompt can SIGPIPE the echo and
# turn a match into a non-match.

# Read input from stdin
input=$(cat) || input=""

# Fail open if jq unavailable
if ! command -v jq &> /dev/null; then
  exit 0
fi

prompt=$(echo "$input" | jq -r '.prompt // ""' 2>/dev/null || echo "")

if [ -z "$prompt" ]; then
  exit 0
fi

# Notification skip: system-generated notifications or automated event payloads
if grep -qE '<task-notification' <<<"$prompt"; then
  exit 0
fi
if grep -qE '^[[:space:]]*<[A-Za-z]' <<<"$prompt"; then
  exit 0
fi

# Mid-orchestration skip: don't nudge if an orchestration is actively running.
STATE_FILE="${CLAUDE_PROJECT_DIR:-.}/.claude/orchestration.local.md"
if [ -f "$STATE_FILE" ]; then
  active=$(awk 'NR == 1 && /^---$/ { f = 1; next } f && /^---$/ { exit } f' "$STATE_FILE" 2>/dev/null | grep '^active:' | sed 's/active: *//' | tr -d '"' || echo "")
  current_phase=$(awk 'NR == 1 && /^---$/ { f = 1; next } f && /^---$/ { exit } f' "$STATE_FILE" 2>/dev/null | grep '^current_phase:' | sed 's/current_phase: *//' | tr -d '"' || echo "")
  fresh=$(find "$STATE_FILE" -mmin -1440 2>/dev/null || echo "")
  if [ "$active" = "true" ] && [ "$current_phase" != "complete" ] && [ -n "$fresh" ]; then
    exit 0
  fi
fi

# From here on, nudge only a short request to change code that gives nothing to
# search for. A missed nudge costs little, because Claude can still ask; a wrong
# one adds an unrelated instruction to the user's prompt.

# Detail is usually present in anything longer than a sentence.
if [ "$(wc -l <<<"$prompt")" -gt 1 ] || [ "$(wc -w <<<"$prompt")" -gt 20 ]; then
  exit 0
fi

# The request itself must be the change: "explain how to fix ..." is a question.
# create, build, update and change are left out because they mostly ask for
# something else ("create a pull request", "update me on ...", "build it").
request='^(please |can you |could you |let'"'"'?s |help me |i want to |we need to )*(implement|add|fix|refactor|rewrite|redesign|improve|optimi[sz]e) '
if ! grep -qiE "$request" <<<"$prompt"; then
  exit 0
fi

# It points at the conversation, or at something a command will show.
if grep -qiE '\b(it|this|that|these|those|them|again|above|me)\b' <<<"$prompt"; then
  exit 0
fi
if grep -qiE '\b(pull request|prs?|commits?|branch|issues?|tickets?|reviewers?|labels?|comments?|typos?|lint|format(ting)?|tests?|build|ci)\b' <<<"$prompt"; then
  exit 0
fi

# It names a target: file name, path, CamelCase or snake_case identifier, or
# quoted text.
if grep -qE '[A-Za-z0-9_-]+\.[a-z]+|/|[A-Za-z][a-z0-9]+[A-Z]|[A-Za-z0-9]_[A-Za-z0-9]|"[^"]+"|`[^`]+`|'"'[^']+'" <<<"$prompt"; then
  exit 0
fi

jq -cn --arg text "This request names a change but no file, function or scope, and a wrong guess would carry through the plan and the code. If the conversation or the repository shows what is meant, say what you assume and go on. If the possible readings would lead to different work, ask the user one question first." \
  '{hookSpecificOutput: {hookEventName: "UserPromptSubmit", additionalContext: $text}}'
exit 0
