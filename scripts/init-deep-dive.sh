#!/bin/bash

# Agent Flow - Deep Dive State Initialization Script
# Creates state file for tracking deep-dive exploration progress

set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/state-file.sh"
trap cleanup EXIT

# Default values
SCOPE="full"
FOCUS_PATH=""

# Print usage
print_usage() {
  cat << 'HELP_EOF'
Agent Flow - Deep Dive Initialization

USAGE:
  init-deep-dive.sh [OPTIONS]

OPTIONS:
  --scope <scope>       Scope of exploration: full (default) or focused
  --focus-path <path>   Path to focus exploration on (requires --scope=focused)
  --refresh             Ignored; every run starts over and archives the old file
  --agent-count <n>     Ignored; accepted for one release
  -h, --help            Show this help message

DESCRIPTION:
  Initializes state tracking for a deep-dive exploration session.
  Creates .claude/deep-dive.local.md with YAML frontmatter to track:
  - Scope (full or focused)
  - Focus path (if focused)
  - Phase progress
  - Agent findings

  An existing file is always archived first, to
  .claude/deep-dive.local.md.bak.<timestamp>.

EXAMPLES:
  # Full codebase exploration
  init-deep-dive.sh

  # Focused exploration on a specific path
  init-deep-dive.sh --scope focused --focus-path src/auth

STATE FILE:
  .claude/deep-dive.local.md

MONITORING:
  # View current state:
  head -50 .claude/deep-dive.local.md

  # Check scope:
  grep '^scope:' .claude/deep-dive.local.md
HELP_EOF
}

# Parse arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    -h|--help)
      print_usage
      exit 0
      ;;
    --scope)
      if [[ -z "${2:-}" ]]; then
        echo "Error: --scope requires an argument (full or focused)" >&2
        exit 1
      fi
      if [[ "$2" != "full" && "$2" != "focused" ]]; then
        echo "Error: --scope must be 'full' or 'focused', got: $2" >&2
        exit 1
      fi
      SCOPE="$2"
      shift 2
      ;;
    --focus-path)
      if [[ -z "${2:-}" ]]; then
        echo "Error: --focus-path requires a path argument" >&2
        exit 1
      fi
      FOCUS_PATH="$2"
      shift 2
      ;;
    --refresh)
      echo "Warning: --refresh is no longer needed and was ignored; every run starts over" >&2
      shift
      ;;
    --agent-count)
      echo "Warning: --agent-count is no longer used and was ignored" >&2
      shift
      if [[ "${1:-}" =~ ^[0-9]+$ ]]; then shift; fi
      ;;
    *)
      echo "Error: Unknown option: $1" >&2
      print_usage
      exit 1
      ;;
  esac
done

# Validate focus-path is provided if scope is focused
if [[ "$SCOPE" == "focused" && -z "$FOCUS_PATH" ]]; then
  echo "Error: --focus-path is required when --scope=focused" >&2
  exit 1
fi

# Create .claude directory if it doesn't exist
mkdir -p .claude

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$SCRIPT_DIR/ensure-gitignore.sh" >/dev/null 2>&1 || true

# Get current timestamp in ISO 8601 format
TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# State file location
STATE_FILE=".claude/deep-dive.local.md"

# Archive any existing file: it may hold findings that took many agents to
# collect. Never reuse an archive name: two runs can start in the same second,
# and cp would write through a link planted there.
ARCHIVE_FILE=""
if [[ -f "$STATE_FILE" ]]; then
  ARCHIVE_BASE="${STATE_FILE}.bak.$(date +%Y%m%d%H%M%S)"
  ARCHIVE_FILE="$ARCHIVE_BASE"
  SUFFIX=2
  while [[ -e "$ARCHIVE_FILE" || -L "$ARCHIVE_FILE" ]]; do
    ARCHIVE_FILE="${ARCHIVE_BASE}-${SUFFIX}"
    SUFFIX=$((SUFFIX + 1))
  done
  cp "$STATE_FILE" "$ARCHIVE_FILE"
  echo "Previous context archived to: $ARCHIVE_FILE"
fi

if [[ -n "$FOCUS_PATH" ]]; then
  FOCUS_PATH_YAML=$(yaml_quote "$FOCUS_PATH")
else
  FOCUS_PATH_YAML="null"
fi
# The body shows the path on one line, where a line break could add a heading
FOCUS_PATH="${FOCUS_PATH//[[:cntrl:]]/ }"

begin_write "$STATE_FILE"
cat > "$TEMP_FILE" << EOF
---
generated: "$TIMESTAMP"
scope: $SCOPE
focus_path: $FOCUS_PATH_YAML
phase: "initializing"
phases:
  parallel_exploration:
    status: "pending"
  synthesis:
    status: "pending"
  compilation:
    status: "pending"
---

# Deep-Dive Context

> Generated: $TIMESTAMP
> Scope: $SCOPE
$(if [[ -n "$FOCUS_PATH" ]]; then echo "> Focus: $FOCUS_PATH"; fi)

## Repository Overview
_Pending parallel exploration..._

## Architecture Map
| Component | Location | Purpose |
|-----------|----------|---------|
| _pending_ | _pending_ | _pending_ |

## Conventions
_Pending exploration..._

## Anti-Patterns (DO NOT)
_Pending exploration..._

## Key Files Quick Reference
| Task | Look Here |
|------|-----------|
| _pending_ | _pending_ |

## Agent Notes
_No additional agent notes_

---

## Exploration Log

### Initialization
- Timestamp: $TIMESTAMP
- Scope: $SCOPE
$(if [[ -n "$FOCUS_PATH" ]]; then echo "- Focus Path: $FOCUS_PATH"; fi)
$(if [[ -n "$ARCHIVE_FILE" ]]; then echo "- Previous Context: $ARCHIVE_FILE"; fi)

EOF

commit_write "$STATE_FILE"

# Output initialization message
cat << EOF
Deep-Dive initialized.

Scope: $SCOPE
$(if [[ -n "$FOCUS_PATH" ]]; then echo "Focus Path: $FOCUS_PATH"; fi)
State File: $STATE_FILE

The sections are placeholders until compile-deep-dive.sh fills them.
EOF

exit 0
