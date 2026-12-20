#!/bin/bash

# Agent Flow State Initialization Script
# Creates .claude/orchestration.local.md, the state file for one /orchestrate run.

set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/state-file.sh"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE_FILE=".claude/orchestration.local.md"
STATE_WRITTEN=false

# Move the existing state file aside. Nothing is deleted, so it can be restored.
archive_state() {
  [[ -e "$STATE_FILE" || -L "$STATE_FILE" ]] || return 0
  local stamp dest n=1
  stamp=$(date -u +%Y%m%dT%H%M%SZ)
  dest=".claude/orchestration.$stamp.local.md"
  while [[ -e "$dest" || -L "$dest" ]]; do
    n=$((n + 1))
    dest=".claude/orchestration.$stamp-$n.local.md"
  done
  if ! mv "$STATE_FILE" "$dest"; then
    echo "Error: could not archive $STATE_FILE. It belongs to an earlier run: don't use its settings." >&2
    return 1
  fi
  echo "Warning: $1; moved $STATE_FILE to $dest (move it back to resume that run)." >&2
}

# If init fails, a state file left by an earlier run must not be picked up as
# this run's state: it may carry a Codex opt-in the user didn't give this time.
on_exit() {
  local rc=$?
  cleanup
  if [[ "$rc" -ne 0 && "$STATE_WRITTEN" == false ]]; then
    archive_state "init failed, so the previous run's state was set aside" || true
  fi
  return 0
}
trap on_exit EXIT

print_usage() {
  cat << 'HELP_EOF'
Agent Flow - State Initialization

USAGE:
  init-orchestration.sh [OPTIONS] --task-stdin      (task text on stdin)
  init-orchestration.sh [OPTIONS] [--] TASK...

Options count only before the task. The same words inside the task are task text.

OPTIONS:
  --task-stdin            Read the task from stdin; use this for text a user typed,
                          so the shell never interprets its quotes, backticks or $()
  --use-deep-dive         Use existing deep-dive context for accelerated exploration
  --codex                 Enable Codex co-review for this run (off by default; same as AGENT_FLOW_CODEX=1)
  --review-panel <list>   Review-panel lenses, comma-separated from: correctness, security,
                          maintainability, tests; or "none" for Lawliet-only review
                          (default: all four, or AGENT_FLOW_REVIEW_PANEL)
  --workdir <abs>         Directory the run changes and verifies
                          (default: git toplevel of the current directory, else the directory itself)
  --max-iterations <n>    Ignored; accepted for one release
  -h, --help              Show this help message

EXAMPLES:
  init-orchestration.sh Add authentication feature
  init-orchestration.sh --use-deep-dive --review-panel none Add user profile page

STATE FILE:
  .claude/orchestration.local.md
  A state file still marked active is moved to .claude/orchestration.<UTC stamp>.local.md first.
  If init fails, any earlier state file is moved aside in the same way.
HELP_EOF
}

# ---------------------------------------------------------------------------
# Arguments: validate everything before touching any file
# ---------------------------------------------------------------------------
TASK=""
TASK_STDIN=false
USE_DEEP_DIVE=false
ENABLE_CODEX=false
WORKDIR=""
VALID_LENSES="correctness security maintainability tests"
REVIEW_PANEL="${AGENT_FLOW_REVIEW_PANEL:-correctness,security,maintainability,tests}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      print_usage
      exit 0
      ;;
    --task-stdin)
      TASK_STDIN=true
      shift
      ;;
    --max-iterations)
      echo "Warning: --max-iterations is no longer used and was ignored" >&2
      shift
      # Only a number is the flag's value; anything else is the task
      if [[ "${1:-}" =~ ^[0-9]+$ ]]; then shift; fi
      ;;
    --use-deep-dive)
      USE_DEEP_DIVE=true
      shift
      ;;
    --codex)
      ENABLE_CODEX=true
      shift
      ;;
    --review-panel)
      [[ -n "${2:-}" ]] || fail "--review-panel requires a comma-separated lens list or \"none\""
      REVIEW_PANEL="$2"
      shift 2
      ;;
    --workdir)
      [[ -n "${2:-}" ]] || fail "--workdir requires an absolute path"
      [[ "$2" == /* ]] || fail "--workdir must be an absolute path, got: $2"
      [[ -d "$2" ]] || fail "--workdir is not a directory: $2"
      WORKDIR="$2"
      shift 2
      ;;
    --)
      shift
      break
      ;;
    --*[[:space:]]*)
      # A whole task passed as one quoted argument that happens to start with --
      break
      ;;
    --*)
      fail "unknown option: $1 (put -- before a task that starts with --)"
      ;;
    *)
      break
      ;;
  esac
done

if [[ "$TASK_STDIN" == true ]]; then
  [[ $# -eq 0 ]] || fail "--task-stdin can't be combined with task words: $*"
  TASK=$(cat)
else
  TASK="$*"
fi

if ! [[ "$TASK" =~ [^[:space:]] ]]; then
  fail "no task description provided (pass it on stdin with --task-stdin, or as arguments)"
fi

# Flags inside the task stay text: enabling Codex because the prose mentions
# --codex would be an opt-in the user never gave.
for flag in --codex --use-deep-dive --review-panel --workdir --max-iterations; do
  if [[ " $TASK " == *[[:space:]]"$flag"[[:space:]]* ]]; then
    echo "Note: $flag inside the task was treated as task text; options count only before the task." >&2
  fi
done

# Validate the review panel into a YAML flow list
PANEL_LIST=""
if [[ "$REVIEW_PANEL" != "none" ]]; then
  set -f
  for lens in ${REVIEW_PANEL//,/ }; do
    case " $VALID_LENSES " in
      *" $lens "*) ;;
      *) fail "unknown review-panel lens '$lens' (valid: $VALID_LENSES, or none)" ;;
    esac
    case ", $PANEL_LIST, " in
      *", $lens, "*) ;;
      *) PANEL_LIST="${PANEL_LIST:+$PANEL_LIST, }$lens" ;;
    esac
  done
  set +f
  [[ -n "$PANEL_LIST" ]] || fail "the review panel is empty; use \"none\" to turn it off"
fi

if [[ -z "$WORKDIR" ]]; then
  WORKDIR=$(git rev-parse --show-toplevel 2>/dev/null || true)
  [[ -n "$WORKDIR" ]] || WORKDIR="$PWD"
fi
WORKDIR=$(cd "$WORKDIR" && pwd -P) || fail "can't enter the working directory"
# The path is later placed in shell commands and prompts
if [[ "$WORKDIR" =~ [[:cntrl:]] ]]; then
  fail "the working directory path contains control characters"
fi

if [[ -n "${AGENT_FLOW_PERSONAL_KB_PATH:-}" ]]; then
  echo "Note: AGENT_FLOW_PERSONAL_KB_PATH is no longer used; agent-flow dropped its personal-KB integration." >&2
fi

# ---------------------------------------------------------------------------
# Set an unfinished run aside, then gather context
# ---------------------------------------------------------------------------
mkdir -p .claude

if [[ -f "$STATE_FILE" && "$(fm_value "$STATE_FILE" active)" == "true" ]]; then
  archive_state "an earlier orchestration was still active"
fi

TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)

DEEP_DIVE_FILE=".claude/deep-dive.local.md"
if [[ -f "$DEEP_DIVE_FILE" && "$(fm_value "$DEEP_DIVE_FILE" phase)" == "complete" ]]; then
  # A project can ship its own deep-dive file. These values are printed for Claude
  # to read, so show them only in the form init-deep-dive.sh writes.
  DEEP_DIVE_SCOPE=$(fm_value "$DEEP_DIVE_FILE" scope)
  [[ "$DEEP_DIVE_SCOPE" =~ ^(full|focused)$ ]] || DEEP_DIVE_SCOPE="unknown"
  DEEP_DIVE_GENERATED=$(fm_value "$DEEP_DIVE_FILE" generated)
  [[ "$DEEP_DIVE_GENERATED" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || DEEP_DIVE_GENERATED="unknown"
  DEEP_DIVE_INFO="scope: $DEEP_DIVE_SCOPE, generated: $DEEP_DIVE_GENERATED"
  if [[ "$USE_DEEP_DIVE" == true ]]; then
    DEEP_DIVE_LINE="Using ($DEEP_DIVE_INFO)"
  else
    DEEP_DIVE_LINE="Available but not requested ($DEEP_DIVE_INFO; use --use-deep-dive)"
  fi
else
  DEEP_DIVE_LINE="Not available"
  if [[ "$USE_DEEP_DIVE" == true ]]; then
    echo "Warning: --use-deep-dive specified but no complete deep-dive context found; run /deep-dive first" >&2
  fi
fi

"$SCRIPT_DIR/ensure-gitignore.sh" >/dev/null 2>&1 || true

# Codex is off unless --codex or AGENT_FLOW_CODEX=1. The typed flag is passed as such,
# because the variable can also come from the project's settings.
CODEX_FLAG=""
if [[ "$ENABLE_CODEX" == true ]]; then CODEX_FLAG="--requested"; fi
CODEX_YAML=$("$SCRIPT_DIR/detect-codex-context.sh" ${CODEX_FLAG:+"$CODEX_FLAG"} 2>/dev/null) || CODEX_YAML='codex:
  available: false
  reason: "detection failed"'
AGENTSVIEW_YAML=$("$SCRIPT_DIR/detect-agentsview-context.sh" 2>/dev/null) || AGENTSVIEW_YAML='agentsview:
  available: false'

if [[ -n "$PANEL_LIST" ]]; then
  PANEL_LINE="$PANEL_LIST (standard and thorough profiles; findings cross-examined, majority adoption)"
else
  PANEL_LINE="none (Lawliet-only review)"
fi
if [[ "$CODEX_YAML" == *"available: true"* ]]; then
  CODEX_LINE="Enabled for this run"
else
  CODEX_LINE="Off ($(printf '%s\n' "$CODEX_YAML" | sed -n 's/^  reason: "\(.*\)"$/\1/p'))"
fi
if [[ "$AGENTSVIEW_YAML" == *"available: true"* ]]; then
  AGENTSVIEW_LINE="Available (session history via the agentsview MCP tools)"
else
  AGENTSVIEW_LINE="Not available"
fi

TASK_YAML=$(yaml_quote "$TASK")
WORKDIR_YAML=$(yaml_quote "$WORKDIR")

# ---------------------------------------------------------------------------
# Write the state file
# ---------------------------------------------------------------------------
begin_write "$STATE_FILE"

cat > "$TEMP_FILE" << EOF
---
active: true
current_phase: "exploration"
started_at: "$TIMESTAMP"
workdir: $WORKDIR_YAML
task: $TASK_YAML
# task_complexity = task-classification tier (not a code-complexity score)
task_complexity: "unclassified"
report_requested: false
intent:
  goal: ""
  description: ""
  actions: ""
  constraints: ""
  assumptions: ""
$CODEX_YAML
review_panel: [$PANEL_LIST]
$AGENTSVIEW_YAML
gates:
  exploration:
    status: "in_progress"
    timestamp: "$TIMESTAMP"
  planning:
    status: "pending"
  implementation:
    status: "pending"
  review:
    status: "pending"
  verification:
    status: "pending"
---

## Orchestration Log

### Session Started
- Task: $TASK_YAML
- Workdir: $WORKDIR
- Started: $TIMESTAMP
- Deep-Dive Context: $DEEP_DIVE_LINE
- Review panel: $PANEL_LINE
- Codex co-review: $CODEX_LINE
- AgentsView: $AGENTSVIEW_LINE

---

EOF

commit_write "$STATE_FILE"
STATE_WRITTEN=true

cat << EOF
Agent Flow initialized.

State file: $(pwd -P)/$STATE_FILE
Workdir: $WORKDIR
Deep-dive context: $DEEP_DIVE_LINE
Review panel: $PANEL_LINE
Codex co-review: $CODEX_LINE
AgentsView: $AGENTSVIEW_LINE

Current phase: exploration
Phases: exploration -> planning -> implementation -> review -> verification -> complete

Output <orchestration-complete>TASK VERIFIED</orchestration-complete> only after every
verification gate has passed; it tells the user the work was checked.
EOF
