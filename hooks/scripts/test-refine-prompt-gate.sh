#!/bin/bash
# test-refine-prompt-gate.sh — plain-bash tests for the refine-prompt-gate.sh
# UserPromptSubmit hook. Most cases check silence: a wrong nudge puts an
# unrelated instruction into the user's prompt.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/refine-prompt-gate.sh"
FAILED=0
SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT
mkdir "$SANDBOX/.claude"

run() { jq -n --arg p "$1" '{prompt: $p}' | CLAUDE_PROJECT_DIR="$SANDBOX" bash "$HOOK" 2>&1; }
fail() { echo "  ✗ $1"; FAILED=$((FAILED+1)); }
nudged() {
  local prompt out
  for prompt in "$@"; do
    out=$(run "$prompt" | jq -r '.hookSpecificOutput | .hookEventName + ": " + .additionalContext' 2>/dev/null || true)
    if [[ "$out" == "UserPromptSubmit: "?* ]]; then echo "  ✓ nudged  $prompt"; else fail "NOT nudged: $prompt"; fi
  done
}
silent() {
  local prompt out
  for prompt in "$@"; do
    out=$(run "$prompt" || echo "exit $?")
    if [[ -z "$out" ]]; then echo "  ✓ silent  ${prompt:0:60}"; else fail "NOT silent: $prompt"; fi
  done
}

echo "Test 1: short change requests without a target"
nudged "fix the login bug" "Implement caching" "please add dark mode" "can you improve performance" "refactor the auth module"
echo

echo "Test 2: prompts that aren't change requests"
silent "explain how to build a habit" "create a pull request" "update me on the release" "how do I implement caching?" \
  "what would change if we add retries?" "build the project" "did you fix the login bug" "don't add anything yet" "hello" ""
echo

echo "Test 3: follow-ups and targets a command will show"
silent "fix it" "add this to the list" "fix those again" "add me as a reviewer" "add a comment to the PR" "fix the typo" "fix the failing tests" "fix lint"
echo

echo "Test 4: requests that name their target or give detail"
silent "fix the crash in parser.py" "add a flag to scripts/run" "refactor UserStore" "fix parse_args" 'add "Export" to the menu' 'fix `main`' \
  "add retries to the upload client with three attempts and exponential backoff and log every failed attempt so support can trace what happened" \
  "$(printf 'add dark mode\n- follow the system setting')"
echo

echo "Test 5: system messages and running orchestrations"
silent "<task-notification>fix the login bug</task-notification>"
printf -- '---\nactive: true\ncurrent_phase: implementation\n---\n' > "$SANDBOX/.claude/orchestration.local.md"
silent "fix the login bug"
touch -t 202001010000 "$SANDBOX/.claude/orchestration.local.md"  # abandoned: older than 24 hours
nudged "fix the login bug"
printf -- '---\nactive: true\ncurrent_phase: complete\n---\n' > "$SANDBOX/.claude/orchestration.local.md"
nudged "fix the login bug"
echo

if [[ "$FAILED" -eq 0 ]]; then echo "✓ All tests passed"; else echo "✗ Failed tests: $FAILED"; exit 1; fi
