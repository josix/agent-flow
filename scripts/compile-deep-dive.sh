#!/bin/bash

# Agent Flow - Deep Dive Compilation Script
# Merges agent findings into the deep-dive context file.
# The file is edited in place: only the sections passed on this call change, so
# a partial update or a bare --mark-complete can't erase earlier findings.

set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/state-file.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/report-sections.sh"
trap cleanup EXIT

STATE_FILE=".claude/deep-dive.local.md"

# Section headings in file order
SECTION_ORDER="Repository Overview|Purpose & Use Cases|Architecture Map|Key Flows|Conventions|Anti-Patterns (DO NOT)|Gotchas & Failure Modes|Key Files Quick Reference|Agent Notes|Exploration Log|Compilation Log"

# Section values, filled by take_section
SEC_overview=""
SEC_tech_stack=""
SEC_entry_points=""
SEC_key_patterns=""
SEC_architecture=""
SEC_conventions=""
SEC_antipatterns=""
SEC_quick_reference=""
SEC_agent_notes=""
SEC_purpose=""
SEC_key_flows=""
SEC_gotchas=""
MARK_COMPLETE=false

# Print usage
print_usage() {
  cat << 'HELP_EOF'
Agent Flow - Deep Dive Compilation

USAGE:
  compile-deep-dive.sh [OPTIONS]

OPTIONS:
  --overview <text>         Repository overview section
  --tech-stack <text>       Technology stack description
  --entry-points <text>     Main entry points
  --key-patterns <text>     Key code patterns
  --architecture <text>     Architecture map (markdown table)
  --conventions <text>      Coding conventions
  --antipatterns <text>     Anti-patterns (DO NOT list)
  --quick-reference <text>  Quick reference table
  --agent-notes <text>      Additional agent findings
  --purpose <text>          Purpose & use cases (optional)
  --key-flows <text>        Key end-to-end flows (optional)
  --gotchas <text>          Gotchas & failure modes (optional)
  --<section>-file <path>   Read that section from a file instead, for example
                            --overview-file notes.md. Use this for markdown.
  --mark-complete           Mark deep-dive as complete. Fails while the
                            overview, architecture, conventions, anti-patterns
                            or quick reference is still a placeholder.
  -h, --help                Show this help message

DESCRIPTION:
  Compiles findings from parallel exploration agents into the
  structured deep-dive.local.md output format.

  Call this script after synthesis to update the deep-dive context
  with merged findings. Only the sections you pass are replaced; everything
  else in the file is kept. An empty value also keeps the existing section.

EXAMPLES:
  # Update overview section
  compile-deep-dive.sh --overview "Node.js TypeScript monorepo with 5 packages"

  # Update multiple sections
  compile-deep-dive.sh \
    --tech-stack "TypeScript, React, Node.js" \
    --entry-points "src/index.ts, src/cli.ts" \
    --conventions "Use strict TypeScript, prefer const"

  # Update a section from a file
  compile-deep-dive.sh --key-flows-file .claude/agent-reports/key-flows.md

  # Mark as complete
  compile-deep-dive.sh --mark-complete

STATE FILE:
  .claude/deep-dive.local.md
HELP_EOF
}

# True when the text is only init/compile placeholder lines.
is_placeholder() {
  ! grep -qvxE '[[:space:]]*|_Pending (parallel )?exploration\.\.\._|_No (overview provided|conventions documented|anti-patterns documented) yet_|\| (Component \| Location \| Purpose|Task \| Look Here) \||\|[-| ]+\||(\| _pending_ )+\|' <<< "$1"
}

# The overview section holds "- **Tech Stack**: ..." style bullets, then a blank
# line, then free text. Print its "bullets" or "text" part ($1) from $2.
overview_part() {
  awk -v part="$1" '
    function is_bullet(l) { return l ~ /^- \*\*(Tech Stack|Entry Points|Key Patterns)\*\*:/ }
    { L[++n] = $0 }
    END {
      cut = 0
      if (is_bullet(L[1])) {
        cut = n
        for (i = 2; i <= n; i++)
          if (L[i-1] ~ /^[[:space:]]*$/ && L[i] ~ /^[^[:space:]]/ && !is_bullet(L[i])) { cut = i - 1; break }
      }
      if (part == "bullets") { for (i = 1; i <= cut; i++) print L[i] }
      else { for (i = cut + 1; i <= n; i++) print L[i] }
    }
  ' <(printf '%s\n' "$2")
}

# Print the bullets in $3 with the one labelled $1 set to $2. Later lines of a
# value are indented so they stay part of their bullet when read back.
set_bullet() {
  awk -v label="$1" -v order="Tech Stack|Entry Points|Key Patterns" '
    BEGIN { n = split(order, o, "|"); for (i = 1; i <= n; i++) if (o[i] == label) rank = i }
    NR == FNR && FNR == 1 { V[++v] = "- **" label "**: " $0; next }
    NR == FNR { V[++v] = ($0 == "") ? "" : "  " $0; next }
    { L[++c] = $0 }
    END {
      for (i = 1; i <= c && !s; i++) if (index(L[i], "- **" label "**:") == 1) s = i
      if (s) {
        e = s + 1
        for (i = e; i <= c; i++) {
          if (L[i] ~ /^[[:space:]]*$/) continue
          if (L[i] !~ /^[[:space:]]/) break
          e = i + 1
        }
      } else {
        for (i = 1; i <= c && !s; i++)
          for (j = rank + 1; j <= n; j++) if (index(L[i], "- **" o[j] "**:") == 1) s = i
        if (!s) s = c + 1
        e = s
      }
      for (i = 1; i < s; i++) print L[i]
      for (i = 1; i <= v; i++) print V[i]
      for (i = e; i <= c; i++) print L[i]
    }
  ' <(printf '%s\n' "$2") <(printf '%s' "${3:+$3$'\n'}")
}

# Print $DOC with the phase fields updated. $2 is the new timestamp, or empty
# to keep the old one (a bare --mark-complete generates no new content).
set_phase() {
  awk -v phase="$1" -v ts="$2" '
    NR == 1 { front = 1; print; next }
    front && $0 == "---" { front = 0; if (!seen) print "phase: \"" phase "\""; print; next }
    front && ts != "" && /^generated:/ { print "generated: \"" ts "\""; next }
    front && /^phase:/ { seen = 1; print "phase: \"" phase "\""; next }
    front && /^  [a-z_]+:/ { key = $1 }
    front && /^    status:/ {
      print "    status: \"" ((key == "compilation:" && phase != "complete") ? "in_progress" : "complete") "\""
      next
    }
    # Written by older versions of init; nothing ever counted them up.
    front && /^    agents_(spawned|completed):/ { next }
    !front && ts != "" && !dated && /^> Generated:/ { dated = 1; print "> Generated: " ts; next }
    { print }
  ' <(printf '%s\n' "$DOC")
}

# Parse arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    -h|--help)
      print_usage
      exit 0
      ;;
    --overview|--tech-stack|--entry-points|--key-patterns|--architecture|--conventions|\
    --antipatterns|--quick-reference|--agent-notes|--purpose|--key-flows|--gotchas|\
    --overview-file|--tech-stack-file|--entry-points-file|--key-patterns-file|--architecture-file|--conventions-file|\
    --antipatterns-file|--quick-reference-file|--agent-notes-file|--purpose-file|--key-flows-file|--gotchas-file)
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

# Check if state file exists
if [[ ! -f "$STATE_FILE" ]]; then
  echo "Error: State file not found: $STATE_FILE" >&2
  echo "Run init-deep-dive.sh first to initialize deep-dive" >&2
  exit 1
fi
check_document "$STATE_FILE"

DOC=$(cat "$STATE_FILE")
ORIGINAL_DOC="$DOC"

# Replace a section only when new content was given
update_section() {
  if [[ -n "$2" ]]; then DOC=$(set_section "$1" "$2"); fi
}

# The overview is built from four flags, so each one is merged on its own
if [[ -n "$SEC_overview$SEC_tech_stack$SEC_entry_points$SEC_key_patterns" ]]; then
  CURRENT=$(get_section "Repository Overview")
  if is_placeholder "$CURRENT"; then CURRENT=""; fi
  BULLETS=$(overview_part bullets "$CURRENT")
  TEXT="${SEC_overview:-$(overview_part text "$CURRENT")}"
  if [[ -n "$SEC_tech_stack" ]]; then BULLETS=$(set_bullet "Tech Stack" "$SEC_tech_stack" "$BULLETS"); fi
  if [[ -n "$SEC_entry_points" ]]; then BULLETS=$(set_bullet "Entry Points" "$SEC_entry_points" "$BULLETS"); fi
  if [[ -n "$SEC_key_patterns" ]]; then BULLETS=$(set_bullet "Key Patterns" "$SEC_key_patterns" "$BULLETS"); fi
  # Leading whitespace would make the text read back as part of the last bullet
  TEXT="${TEXT#"${TEXT%%[![:space:]]*}"}"
  if [[ -n "$BULLETS" && -n "$TEXT" ]]; then BULLETS+=$'\n\n'; fi
  update_section "Repository Overview" "$BULLETS$TEXT"
fi
update_section "Purpose & Use Cases" "$SEC_purpose"
update_section "Architecture Map" "$SEC_architecture"
update_section "Key Flows" "$SEC_key_flows"
update_section "Conventions" "$SEC_conventions"
update_section "Anti-Patterns (DO NOT)" "$SEC_antipatterns"
update_section "Gotchas & Failure Modes" "$SEC_gotchas"
update_section "Key Files Quick Reference" "$SEC_quick_reference"
update_section "Agent Notes" "$SEC_agent_notes"

TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)
PHASE="compilation"

# /orchestrate trusts a complete file instead of exploring, so a file that still
# has placeholders must not get that phase.
if [[ "$MARK_COMPLETE" == true ]]; then
  PHASE="complete"
  MISSING=""
  for SECTION in "Repository Overview" "Architecture Map" "Conventions" "Anti-Patterns (DO NOT)" "Key Files Quick Reference"; do
    if is_placeholder "$(get_section "$SECTION")"; then MISSING+="  - $SECTION"$'\n'; fi
  done
  if [[ -n "$MISSING" ]]; then
    echo "Error: --mark-complete refused; these sections have no content yet:" >&2
    printf '%s' "$MISSING" >&2
    echo "Nothing was written, including any sections passed on this call" >&2
    exit 1
  fi
fi

if [[ "$DOC" == "$ORIGINAL_DOC" ]]; then
  if [[ "$MARK_COMPLETE" != true ]]; then
    echo "Deep-Dive context unchanged: no new section content was given."
    exit 0
  fi
  DOC=$(set_phase "$PHASE" "")
else
  DOC=$(set_phase "$PHASE" "$TIMESTAMP")
  if ! grep -qx '## Compilation Log' <<< "$DOC"; then
    DOC+=$'\n\n---\n\n## Compilation Log'
  fi
  DOC+=$'\n\n### Compiled\n'"- Timestamp: $TIMESTAMP"$'\n'"- Phase: $PHASE"
  if [[ "$MARK_COMPLETE" == true ]]; then
    DOC+=$'\n- Status: **COMPLETE** - Ready for use with /orchestrate --use-deep-dive'
  fi
fi

begin_write "$STATE_FILE"
printf '%s\n' "$DOC" > "$TEMP_FILE"
commit_write "$STATE_FILE"

# Output status
echo "Deep-Dive context compiled."
echo "  State File: $STATE_FILE"
echo "  Phase: $PHASE"
echo "  Timestamp: $TIMESTAMP"

if [[ "$MARK_COMPLETE" == true ]]; then
  echo ""
  echo "Deep-Dive is COMPLETE and ready for use."
  echo "Use: /orchestrate --use-deep-dive <task>"
fi

exit 0
