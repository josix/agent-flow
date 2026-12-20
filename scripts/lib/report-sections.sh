# shellcheck shell=bash
# Section editing shared by compile-deep-dive.sh and compile-research-report.sh.
# Source it after lib/state-file.sh. The caller defines SECTION_ORDER (the "## "
# headings in file order, separated by |), DOC (the document text) and one empty
# SEC_<name> variable for each section flag.

# Store a section value from --<name> <text> or --<name>-file <path>.
# The file form exists so callers never have to quote agent-written markdown
# on a command line, where backticks and $() would run.
take_section() {
  local flag="$1" name value var
  if [[ $# -lt 2 ]]; then
    echo "Error: $flag requires an argument" >&2
    exit 1
  fi
  name="${flag#--}"
  if [[ "$name" == *-file ]]; then
    name="${name%-file}"
    if [[ -d "$2" || ! -r "$2" ]]; then
      echo "Error: $flag cannot read file: $2" >&2
      exit 1
    fi
    value=$(cat "$2")
    if [[ -z "$value" ]]; then
      echo "Warning: $flag: $2 is empty; keeping the existing section" >&2
    fi
  else
    value="$2"
  fi
  var="SEC_${name//-/_}"
  if [[ -n "${!var}" ]]; then
    echo "Error: --$name was given more than once" >&2
    exit 1
  fi
  printf -v "$var" '%s' "$value"
}

# A section runs from its heading to the next heading in SECTION_ORDER, not to
# the next "## " line: agent-written content has its own "## " headings, and
# stopping at those would drop everything after them.

# Print the body of section $1 of $DOC, without surrounding blank lines.
get_section() {
  awk -v h="## $1" -v order="$SECTION_ORDER" '
    BEGIN { n = split(order, o, "|"); for (i = 1; i <= n; i++) known["## " o[i]] = i }
    found && ($0 in known) { exit }
    found { L[++c] = $0 }
    $0 == h { found = 1 }
    END {
      s = 1
      while (s <= c && L[s] ~ /^[[:space:]]*$/) s++
      while (c >= s && L[c] ~ /^[[:space:]]*$/) c--
      for (i = s; i <= c; i++) print L[i]
    }
  ' <(printf '%s\n' "$DOC")
}

# Print $DOC with the body of section $1 replaced by $2. A missing section is
# inserted at its place in SECTION_ORDER. A content line that equals a section
# heading gets one leading space: it renders the same, but a later run can't
# mistake it for the section boundary.
set_section() {
  awk -v h="## $1" -v order="$SECTION_ORDER" '
    BEGIN { n = split(order, o, "|"); for (i = 1; i <= n; i++) known["## " o[i]] = i }
    NR == FNR { B[++b] = (($0 in known) ? " " : "") $0; next }
    { L[++c] = $0 }
    END {
      for (i = 1; i <= c && !e; i++) {
        if (s && (L[i] in known)) e = i
        if (L[i] == h) s = i
      }
      if (!s) {
        for (i = 1; i <= c && !e; i++) if ((L[i] in known) && known[L[i]] > known[h]) e = i
      }
      if (!e) e = c + 1
      # The "---" rule above the log belongs to the log, not to the section.
      if (e <= c && L[e] ~ /^## (Exploration|Compilation) Log$/) {
        k = e - 1
        while (k > s && L[k] ~ /^[[:space:]]*$/) k--
        if (k > s && L[k] == "---") e = k
      }
      last = s ? s - 1 : e - 1
      for (i = 1; i <= last; i++) print L[i]
      if (!s && last > 0 && L[last] != "") print ""
      print h
      for (i = 1; i <= b; i++) print B[i]
      if (e <= c) print ""
      for (i = e; i <= c; i++) print L[i]
    }
  ' <(printf '%s\n' "$2") <(printf '%s\n' "$DOC")
}

# Stop before writing when the file can't be edited safely.
check_document() {
  local duplicate
  if ! has_frontmatter "$1"; then
    echo "Error: $1 has no frontmatter block; not changing it" >&2
    exit 1
  fi
  duplicate=$(awk -v order="$SECTION_ORDER" '
    BEGIN { n = split(order, o, "|"); for (i = 1; i <= n; i++) known["## " o[i]] = i }
    ($0 in known) && ++seen[$0] == 2 { print; exit }
  ' "$1")
  if [[ -n "$duplicate" ]]; then
    echo "Error: $1 contains the heading \"$duplicate\" more than once, so it is unclear which one is the section; not changing it" >&2
    echo "Rename or indent the extra heading, then run this again" >&2
    exit 1
  fi
}
