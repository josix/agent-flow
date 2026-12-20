#!/bin/bash

# Agent Flow - Research Report Compilation Script
# Merges section content into an existing research report.
# The file is edited in place: only the sections passed on this call change, so
# nothing else in the report can be lost.

set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/state-file.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/report-sections.sh"
trap cleanup EXIT

# Check whether a section value is empty or still a stub placeholder.
# Matches only when the trimmed content is exactly the stub string
# "_pending..._", the exploratory N/A string "_N/A — exploratory_",
# or empty/whitespace-only — not merely contains those substrings.
is_stub_or_empty() {
  local val
  # Trim leading and trailing whitespace
  val="${1#"${1%%[![:space:]]*}"}"
  val="${val%"${val##*[![:space:]]}"}"
  [[ -z "$val" || "$val" == "_pending..._" || "$val" == "_N/A — exploratory_" ]]
}

# Section headings in file order
SECTION_ORDER="Summary|Findings|Plan / Recommendations|Open Questions|Sources & Evidence"

# Default values; SEC_* are filled by take_section
REPORT_PATH=""
SEC_summary=""
SEC_findings=""
SEC_plan=""
SEC_open_questions=""
SEC_sources=""
MARK_COMPLETE=false

# Print usage
print_usage() {
  cat << 'HELP_EOF'
Agent Flow - Research Report Compilation

USAGE:
  compile-research-report.sh --report-path <file> [OPTIONS]

OPTIONS:
  --report-path <file>    Path to research report file (required)
  --summary <text>        Summary section content
  --findings <text>       Findings section content
  --plan <text>           Plan / Recommendations section content
  --open-questions <text> Open Questions section content
  --sources <text>        Sources & Evidence section content
  --<section>-file <path> Read that section from a file instead, for example
                          --findings-file notes.md. Use this for markdown.
  --mark-complete         Mark report as complete (validates required sections)
  -h, --help              Show this help message

DESCRIPTION:
  Compiles findings into an existing research report artifact.
  Only the sections you pass are replaced; everything else in the file is
  kept. An empty value also keeps the existing section. A section runs to the
  next report heading, so it may contain its own "## " headings.
  With --mark-complete, validates that required sections are filled.

EXAMPLES:
  # Update findings
  compile-research-report.sh --report-path .claude/research-foo-20260612T093000Z.local.md \
    --findings "Found that tokens expire due to clock skew"

  # Mark complete (validates sections first)
  compile-research-report.sh --report-path .claude/research-foo-20260612T093000Z.local.md \
    --summary "Root cause identified" \
    --findings "..." \
    --plan "..." \
    --mark-complete
HELP_EOF
}

# Print $DOC with the status fields and the "> Updated:" line set.
# The path goes through the environment because awk -v would read backslashes
# in it as escapes.
set_status() {
  REPORT_PATH="$REPORT_PATH" awk -v status="$1" -v synthesis="$2" -v ts="$3" '
    NR == 1 { front = 1; print; next }
    front && $0 == "---" { front = 0; if (!seen) print "status: \"" status "\""; print; next }
    front && /^status:/ { seen = 1; print "status: \"" status "\""; next }
    front && /^report_path:/ { print "report_path: \"" ENVIRON["REPORT_PATH"] "\""; next }
    front && /^  exploration:/ { print "  exploration: complete"; next }
    front && /^  synthesis:/ { print "  synthesis: " synthesis; next }
    !front && /^## / { body = 1 }
    !front && !body && /^> Updated:/ { next }
    { print }
    !front && !body && /^> Generated:/ { print "> Updated: " ts }
  ' <(printf '%s\n' "$DOC")
}

# Parse arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    -h|--help)
      print_usage
      exit 0
      ;;
    --report-path)
      if [[ -z "${2:-}" ]]; then
        echo "Error: --report-path requires a file argument" >&2
        exit 1
      fi
      REPORT_PATH="$2"
      shift 2
      ;;
    --summary|--findings|--plan|--open-questions|--sources|\
    --summary-file|--findings-file|--plan-file|--open-questions-file|--sources-file)
      take_section "$@"
      shift 2
      ;;
    --mark-complete)
      MARK_COMPLETE=true
      shift
      ;;
    *)
      echo "Error: Unknown option: $1" >&2
      print_usage
      exit 1
      ;;
  esac
done

# Validate required args
if [[ -z "$REPORT_PATH" ]]; then
  echo "Error: --report-path is required" >&2
  exit 1
fi

# Guard against path traversal: report must reside under .claude/
if [[ "$REPORT_PATH" != .claude/* ]]; then
  echo "Error: --report-path must be under .claude/ (got: $REPORT_PATH)" >&2
  exit 1
fi
if [[ "$REPORT_PATH" == *..* ]]; then
  echo "Error: --report-path must not contain path traversal components (got: $REPORT_PATH)" >&2
  exit 1
fi

# Check if report file exists
if [[ ! -f "$REPORT_PATH" ]]; then
  echo "Error: Report file not found: $REPORT_PATH" >&2
  echo "Run init-research-report.sh first to initialize the report" >&2
  exit 1
fi

check_document "$REPORT_PATH"

TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)
DOC=$(cat "$REPORT_PATH")
CURRENT_SCOPE=$(fm_value "$REPORT_PATH" scope)
CURRENT_SCOPE="${CURRENT_SCOPE:-research}"

# Replace a section only when new content was given
update_section() {
  if [[ -n "$2" ]]; then DOC=$(set_section "$1" "$2"); fi
}
update_section "Summary" "$SEC_summary"
update_section "Findings" "$SEC_findings"
update_section "Plan / Recommendations" "$SEC_plan"
update_section "Open Questions" "$SEC_open_questions"
update_section "Sources & Evidence" "$SEC_sources"

STATUS="synthesis"
SYNTHESIS_STATUS="in_progress"

# Structural completeness gate for --mark-complete
if [[ "$MARK_COMPLETE" == true ]]; then
  STATUS="complete"
  SYNTHESIS_STATUS="complete"
  for SECTION in "Summary" "Findings"; do
    if is_stub_or_empty "$(get_section "$SECTION")"; then
      echo "Error: --mark-complete requires a non-empty $SECTION section" >&2
      exit 1
    fi
  done
  # Plan required only for scope=research; exploratory renders N/A
  if is_stub_or_empty "$(get_section "Plan / Recommendations")"; then
    if [[ "$CURRENT_SCOPE" == "research" ]]; then
      echo "Error: --mark-complete requires a non-empty Plan / Recommendations section for scope=research" >&2
      exit 1
    fi
    update_section "Plan / Recommendations" "_N/A — exploratory_"
  fi
fi

DOC=$(set_status "$STATUS" "$SYNTHESIS_STATUS" "$TIMESTAMP")

begin_write "$REPORT_PATH"
printf '%s\n' "$DOC" > "$TEMP_FILE"
commit_write "$REPORT_PATH"

echo "Research report compiled."
echo "  Report Path: $REPORT_PATH"
echo "  Status: $STATUS"
echo "  Timestamp: $TIMESTAMP"

if [[ "$MARK_COMPLETE" == true ]]; then
  echo ""
  echo "Research report is COMPLETE and ready for review."
fi

exit 0
