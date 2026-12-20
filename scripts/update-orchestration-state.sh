#!/bin/bash

# Agent Flow State Update Script
# Updates .claude/orchestration.local.md, the state file of one /orchestrate run.

set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/state-file.sh"

STATE_FILE=".claude/orchestration.local.md"
trap cleanup EXIT

print_usage() {
  cat << 'HELP_EOF'
Agent Flow - State Update

USAGE:
  update-orchestration-state.sh [OPTIONS]

OPTIONS:
  --phase <phase>                  Update current phase (exploration, planning, implementation, review, verification, complete)
  --gate-result <result>           Log gate result (passed, failed, skipped, unverified)
  --agent <name>                   Agent that performed the action (Riko, Senku, Loid, Lawliet, Alphonse)
  --message <text>                 Log message for the action
  --message-stdin                  Read the log message from stdin
  --complete                       Mark orchestration as complete
  --set-task-complexity <value>    Set task_complexity (task-classification tier, not a code-complexity score)
  --set-report-requested <value>   Set report_requested flag (true or false)
  --set-intent-<key> <value>       Set intent.<key>: goal, description, actions, constraints or assumptions
  --set-intent-stdin <key>         Read intent.<key> from stdin
  --iteration <n>                  Ignored; accepted for one release
  --set-codex-divergence-rounds <n>  Ignored; accepted for one release
  -h, --help                       Show this help message

Use a -stdin form for text that came from a user or an agent, so the shell never
interprets its quotes, backticks or $(). One call can read only one value from stdin.
A value containing line breaks is stored as one quoted line with \n escapes.

EXAMPLES:
  # Move to planning phase
  update-orchestration-state.sh --phase planning --gate-result passed --agent Riko --message "Found 5 relevant files"

  # Mark gate as failed
  update-orchestration-state.sh --gate-result failed --agent Alphonse --message "3 tests failing"

  # Mark as complete
  update-orchestration-state.sh --complete --agent Alphonse --message "All tests passing"

STATE FILE:
  .claude/orchestration.local.md
HELP_EOF
}

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------
PHASE=""
GATE_RESULT=""
COMPLETE=false
AGENT=""
MESSAGE=""
TASK_COMPLEXITY=""
REPORT_REQUESTED=""
INTENT_KEYS="goal description actions constraints assumptions"
INTENT_goal=""
INTENT_description=""
INTENT_actions=""
INTENT_constraints=""
INTENT_assumptions=""
INTENT_SET=false
STDIN_TARGET=""

# set_intent <key> <text>
set_intent() {
  [[ "$2" =~ [^[:space:]] ]] || fail "intent $1 is empty"
  case "$1" in
    goal) INTENT_goal="$2" ;;
    description) INTENT_description="$2" ;;
    actions) INTENT_actions="$2" ;;
    constraints) INTENT_constraints="$2" ;;
    assumptions) INTENT_assumptions="$2" ;;
  esac
  INTENT_SET=true
}

claim_stdin() {
  [[ -z "$STDIN_TARGET" ]] || fail "only one option per call can read stdin"
  STDIN_TARGET="$1"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      print_usage
      exit 0
      ;;
    --complete)
      COMPLETE=true
      shift
      continue
      ;;
    --message-stdin)
      claim_stdin message
      shift
      continue
      ;;
    --iteration|--set-codex-divergence-rounds)
      echo "Warning: $1 is no longer used and was ignored" >&2
      shift
      if [[ "${1:-}" =~ ^[0-9]+$ ]]; then shift; fi
      continue
      ;;
    --phase|--gate-result|--agent|--message|--set-task-complexity|--set-report-requested|--set-intent-stdin) ;;
    --set-intent-goal|--set-intent-description|--set-intent-actions|--set-intent-constraints|--set-intent-assumptions) ;;
    *)
      echo "Error: Unknown option: $1" >&2
      print_usage >&2
      exit 1
      ;;
  esac

  # Every remaining option takes a value
  [[ -n "${2:-}" ]] || fail "$1 requires a value"
  case "$1" in
    --phase)
      case "$2" in
        exploration|planning|implementation|review|verification|complete) PHASE="$2" ;;
        *) fail "--phase must be one of exploration, planning, implementation, review, verification, complete (got: $2)" ;;
      esac
      ;;
    --gate-result)
      case "$2" in
        passed|failed|skipped|unverified) GATE_RESULT="$2" ;;
        *) fail "--gate-result must be passed, failed, skipped or unverified (got: $2)" ;;
      esac
      ;;
    --agent)
      # The log has one line per field, so a line break here could forge another field
      if [[ "$2" =~ [[:cntrl:]] ]]; then fail "--agent must be a single line"; fi
      AGENT="$2"
      ;;
    --message)
      MESSAGE="$2"
      ;;
    --set-task-complexity)
      TASK_COMPLEXITY="$2"
      ;;
    --set-report-requested)
      case "$2" in
        true|false) REPORT_REQUESTED="$2" ;;
        *) fail "--set-report-requested must be true or false, got: $2" ;;
      esac
      ;;
    --set-intent-stdin)
      case " $INTENT_KEYS " in
        *" $2 "*) claim_stdin "$2" ;;
        *) fail "--set-intent-stdin must be one of: $INTENT_KEYS (got: $2)" ;;
      esac
      ;;
    --set-intent-*)
      set_intent "${1#--set-intent-}" "$2"
      ;;
  esac
  shift 2
done

if [[ ! -f "$STATE_FILE" ]]; then
  echo "Error: State file not found: $STATE_FILE" >&2
  echo "Run init-orchestration.sh first to initialize orchestration" >&2
  exit 1
fi
if ! has_frontmatter "$STATE_FILE"; then
  fail "$STATE_FILE has no complete frontmatter block; run init-orchestration.sh to start again"
fi

if [[ -n "$STDIN_TARGET" ]]; then
  STDIN_TEXT=$(cat)
  if [[ "$STDIN_TARGET" == message ]]; then
    [[ "$STDIN_TEXT" =~ [^[:space:]] ]] || fail "--message-stdin got no text on stdin"
    MESSAGE="$STDIN_TEXT"
  else
    set_intent "$STDIN_TARGET" "$STDIN_TEXT"
  fi
fi

# ---------------------------------------------------------------------------
# Rewrite the frontmatter
# ---------------------------------------------------------------------------
TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)

CURRENT_PHASE=$(fm_value "$STATE_FILE" current_phase)
NEW_PHASE="${PHASE:-$CURRENT_PHASE}"
if [[ "$COMPLETE" == true ]]; then
  NEW_PHASE="complete"
fi

# The line of an intent key as it stands in the state file
current_intent_line() {
  frontmatter "$STATE_FILE" | awk -v k="  $1:" '
    /^[^ #]/ { in_intent = /^intent:/ }
    in_intent && index($0, k) == 1 && !n++ { print }'
}

print_intent_block() {
  local key var line
  echo "intent:"
  for key in $INTENT_KEYS; do
    var="INTENT_$key"
    if [[ -n "${!var}" ]]; then
      line="  $key: $(yaml_quote "${!var}")"
    else
      line=$(current_intent_line "$key")
    fi
    printf '%s\n' "${line:-  $key: \"\"}"
  done
}

# Sections are tracked so that a key only matches inside its own block. Keys this
# script doesn't know, such as those in files written by older versions, are kept.
print_frontmatter() {
  local line section="" gate="" seen=" "
  while IFS= read -r line; do
    case "$line" in
      \#*)
        printf '%s\n' "$line"
        continue
        ;;
      [!\ ]*:*)
        section="${line%%:*}"
        gate=""
        seen="$seen$section "
        ;;
    esac
    case "$section" in
      current_phase) line="current_phase: \"$NEW_PHASE\"" ;;
      active)
        if [[ "$COMPLETE" == true ]]; then line="active: false"; fi
        ;;
      task_complexity)
        if [[ -n "$TASK_COMPLEXITY" ]]; then line="task_complexity: $(yaml_quote "$TASK_COMPLEXITY")"; fi
        ;;
      report_requested)
        if [[ -n "$REPORT_REQUESTED" ]]; then line="report_requested: $REPORT_REQUESTED"; fi
        ;;
      intent)
        case "$line" in
          "intent:"*) print_intent_block; continue ;;
          "  goal:"*|"  description:"*|"  actions:"*|"  constraints:"*|"  assumptions:"*) continue ;;
        esac
        ;;
      gates)
        case "$line" in
          "  "[!\ ]*:*) gate="${line#  }"; gate="${gate%%:*}" ;;
          "    status:"*)
            if [[ -n "$GATE_RESULT" && "$gate" == "$CURRENT_PHASE" ]]; then
              line="    status: \"$GATE_RESULT\""
            fi
            ;;
        esac
        ;;
    esac
    printf '%s\n' "$line"
  done < <(frontmatter "$STATE_FILE")

  # Values set for keys the file didn't have
  if [[ "$seen" != *" current_phase "* && -n "$NEW_PHASE" ]]; then echo "current_phase: \"$NEW_PHASE\""; fi
  if [[ "$seen" != *" active "* && "$COMPLETE" == true ]]; then echo "active: false"; fi
  if [[ "$seen" != *" task_complexity "* && -n "$TASK_COMPLEXITY" ]]; then
    echo "task_complexity: $(yaml_quote "$TASK_COMPLEXITY")"
  fi
  if [[ "$seen" != *" report_requested "* && -n "$REPORT_REQUESTED" ]]; then
    echo "report_requested: $REPORT_REQUESTED"
  fi
  if [[ "$seen" != *" intent "* && "$INTENT_SET" == true ]]; then print_intent_block; fi
}

# A message stays plain text unless it has line breaks or other control
# characters, or starts with a quote; then it is one quoted line, so it can't
# forge another log field or heading.
MESSAGE_LINE=$(yaml_quote "$MESSAGE")
case "$MESSAGE_LINE" in
  '"\"'*|*'\n'*|*'\t'*|*'\u'*) ;;
  *) MESSAGE_LINE="$MESSAGE" ;;
esac

begin_write "$STATE_FILE"
{
  echo "---"
  print_frontmatter
  echo "---"

  # Append everything after frontmatter
  awk 'c >= 2 { print; next } /^---$/ { c++ }' "$STATE_FILE"

  if [[ -n "$AGENT" || -n "$MESSAGE" ]]; then
    # A gate result belongs to the phase it closes (the gate rewritten above),
    # so log it under that phase, not the one being entered.
    LOG_PHASE="$NEW_PHASE"
    if [[ -n "$GATE_RESULT" ]]; then LOG_PHASE="$CURRENT_PHASE"; fi
    echo ""
    echo "### Phase: $(printf '%s\n' "$LOG_PHASE" | awk '{ print toupper(substr($0, 1, 1)) substr($0, 2) }')"
    if [[ -n "$AGENT" ]]; then printf -- '- Agent: %s\n' "$AGENT"; fi
    if [[ -n "$MESSAGE" ]]; then printf -- '- Message: %s\n' "$MESSAGE_LINE"; fi
    if [[ -n "$GATE_RESULT" ]]; then echo "- Gate: $GATE_RESULT"; fi
    echo "- Timestamp: $TIMESTAMP"
    echo ""
  fi
} > "$TEMP_FILE"

commit_write "$STATE_FILE"

echo "Orchestration state updated."
echo "  Phase: $CURRENT_PHASE -> $NEW_PHASE"
if [[ -n "$GATE_RESULT" ]]; then
  echo "  Gate Result: $GATE_RESULT"
fi
if [[ "$COMPLETE" == true ]]; then
  echo ""
  echo "Orchestration marked as COMPLETE."
fi
