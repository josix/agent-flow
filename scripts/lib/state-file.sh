# shellcheck shell=bash
# Helpers shared by the scripts that write state files. Source it right after
# `set -euo pipefail`, before any cd:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib/state-file.sh"

TEMP_FILE=""

# Use as, or from, the EXIT trap of every script that calls begin_write.
cleanup() {
  if [[ -n "$TEMP_FILE" ]]; then rm -f "$TEMP_FILE" || true; fi
  return 0
}

fail() {
  echo "Error: $1" >&2
  exit 1
}

# begin_write <target>: create $TEMP_FILE next to the target, then write to it.
# mktemp picks an unused name and never follows a link. With a name that can be
# guessed, such as one built from the PID, a symlink committed to the project
# could send the write to a file outside it.
begin_write() {
  TEMP_FILE=$(mktemp "$1.tmp.XXXXXX")
  # mktemp makes the file private: give it the target's mode, or the usual one
  if [[ -f "$1" && ! -L "$1" ]] && cp -p "$1" "$TEMP_FILE" 2>/dev/null; then
    chmod u+w "$TEMP_FILE"
  else
    chmod "$(printf '%o' $((0666 & ~$(umask))))" "$TEMP_FILE"
  fi
}

# commit_write <target>: move $TEMP_FILE into place in one step, so readers and
# interrupted runs never see half a file.
commit_write() {
  # mv would put the file inside a directory, including one a symlink points to
  if [[ -d "$1" ]]; then fail "$1 is a directory or a link to one; not writing there"; fi
  mv "$TEMP_FILE" "$1"
  TEMP_FILE=""
}

# Frontmatter is the block between the first two `---` lines only. A sed range
# would reopen at the body's `---` separator and pull in body lines.
frontmatter() {
  awk 'NR == 1 && /^---$/ { f = 1; next } f && /^---$/ { exit } f' "$1"
}

# True when the file starts with a complete frontmatter block.
has_frontmatter() {
  awk 'NR == 1 && !/^---$/ { exit } /^---$/ { n++ } END { exit !(n >= 2) }' "$1"
}

# Print the first top-level `key: value` in a file's frontmatter (empty if absent).
fm_value() {
  frontmatter "$1" | awk -v k="$2:" 'index($0, k) == 1 && !n++ {
    s = substr($0, length(k) + 1); sub(/^ +/, "", s); gsub(/"/, "", s); print s }'
}

# Encode text as a one-line double-quoted scalar, valid as both YAML and JSON.
# Line breaks are escaped, not dropped, so no input can start a new key or close
# the frontmatter and the original text can be decoded.
yaml_quote() {
  printf '%s\n' "$1" | LC_ALL=C awk '
    function rep(s, from, to,    out, i) {
      while ((i = index(s, from))) { out = out substr(s, 1, i - 1) to; s = substr(s, i + length(from)) }
      return out s
    }
    BEGIN { printf "\"" }
    {
      s = rep(rep($0, "\\", "\\\\"), "\"", "\\\"")
      s = rep(s, "\t", "\\t")
      for (c = 1; c < 32; c++) if (c != 9 && c != 10) s = rep(s, sprintf("%c", c), sprintf("\\u%04x", c))
      s = rep(s, "\177", "\\u007f")
      # U+0085, U+2028 and U+2029 count as line breaks in YAML
      s = rep(s, "\302\205", "\\u0085")
      s = rep(rep(s, "\342\200\250", "\\u2028"), "\342\200\251", "\\u2029")
      printf "%s%s", (NR > 1 ? "\\n" : ""), s
    }
    END { printf "\"\n" }'
}
