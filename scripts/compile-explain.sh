#!/usr/bin/env bash

# Agent Flow - Explain Compilation Script
# Lints the module fragments, then assembles them into explain-out/index.html.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATES_DIR="$(cd "$SCRIPT_DIR/.." && pwd)/templates/explain"
EXPLAIN_OUT="explain-out"
BRIEFS_DIR=".claude/explain-briefs"

MODULE_SLUG=""
REVISE_SLUG=""
LINT_ARGS=()

print_usage() {
  cat << 'HELP_EOF'
Agent Flow - Explain Compilation

USAGE:
  compile-explain.sh [--module <slug> | --revise <slug>] [--strict] [--no-lint]

OPTIONS:
  --module <slug>   The module just written: its brief gives the page title,
                    language and footer. Pass it whenever you know the slug.
  --revise <slug>   Like --module, and resets that module to "pending" in
                    status.json after its fragment was rewritten
  --strict          Fail on lint warnings too
  --no-lint         Skip the style rules. Active content (scripts, event
                    handlers, ...) still fails: the page opens in a browser.
  -h, --help        Show this help and exit 0

DESCRIPTION:
  Lints every .claude/explain-briefs/*.fragment.html and assembles all of them
  into explain-out/index.html. Keeps the states and notes in
  explain-out/status.json. On any error it exits non-zero and leaves the
  previous index.html and status.json untouched.
HELP_EOF
}

fail() {
  echo "Error: $1" >&2
  exit 1
}

# The slug becomes part of a file path, so anything but a plain name is refused.
check_slug() { # <option> <value>; prints the slug
  printf '%s' "$2" | "$SCRIPT_DIR/explain-slug.sh" --check 2>/dev/null \
    || fail "$1 needs a module slug (letters, digits, - and _), got: '$2'"
}

while [[ $# -gt 0 ]]; do
  case $1 in
    -h|--help)
      print_usage
      exit 0
      ;;
    --module)
      MODULE_SLUG=$(check_slug "$1" "${2:-}")
      shift 2
      ;;
    --revise)
      REVISE_SLUG=$(check_slug "$1" "${2:-}")
      shift 2
      ;;
    --strict|--no-lint)
      LINT_ARGS+=("$1")
      shift
      ;;
    *)
      echo "Error: Unknown option: $1" >&2
      print_usage >&2
      exit 1
      ;;
  esac
done

if [[ -n "$MODULE_SLUG" && -n "$REVISE_SLUG" ]]; then
  fail "use either --module or --revise, not both"
fi
PAGE_SLUG="${REVISE_SLUG:-$MODULE_SLUG}"

[[ -d "$BRIEFS_DIR" ]] || fail "$BRIEFS_DIR not found. Run /agent-flow:explain first."
for template in _base.html styles.css main.js; do
  [[ -f "$TEMPLATES_DIR/$template" ]] || fail "$TEMPLATES_DIR/$template not found."
done

# A repository can contain this link; following it would overwrite files elsewhere.
[[ ! -L "$EXPLAIN_OUT" ]] || fail "$EXPLAIN_OUT is a symbolic link. Remove it, then run this again."

shopt -s nullglob
FRAGMENT_FILES=("$BRIEFS_DIR"/*.fragment.html)
shopt -u nullglob

if [[ -n "$PAGE_SLUG" && ! -f "$BRIEFS_DIR/$PAGE_SLUG.fragment.html" ]]; then
  fail "fragment not found: $BRIEFS_DIR/$PAGE_SLUG.fragment.html"
fi

if [[ ${#FRAGMENT_FILES[@]} -eq 0 ]]; then
  echo "Warning: no fragment files found in $BRIEFS_DIR — writing an empty course to $EXPLAIN_OUT/index.html" >&2
else
  if [[ -z "$PAGE_SLUG" ]]; then
    PAGE_SLUG="$(basename "${FRAGMENT_FILES[0]}" .fragment.html)"
    if [[ ${#FRAGMENT_FILES[@]} -gt 1 ]]; then
      echo "Note: no --module given; taking the page title from '$PAGE_SLUG'." >&2
    fi
  fi
  # Every fragment is linted, also with --revise: they all end up in the page.
  if ! python3 "$SCRIPT_DIR/lib/explain-lint.py" ${LINT_ARGS[@]+"${LINT_ARGS[@]}"} "${FRAGMENT_FILES[@]}"; then
    echo "compile-explain.sh: lint failed — $EXPLAIN_OUT/index.html was not updated" >&2
    exit 1
  fi
fi

mkdir -p "$EXPLAIN_OUT"
"$SCRIPT_DIR/ensure-gitignore.sh" >/dev/null 2>&1 || true

if ! python3 "$SCRIPT_DIR/lib/explain-assemble.py" \
  "$BRIEFS_DIR" "$TEMPLATES_DIR" "$EXPLAIN_OUT" "$PAGE_SLUG" "$REVISE_SLUG"; then
  echo "compile-explain.sh: assembly failed — $EXPLAIN_OUT/index.html was not updated" >&2
  exit 1
fi

echo "compile-explain.sh: assembly complete."
echo "  Output:  ${EXPLAIN_OUT}/index.html"
echo "  Modules: ${#FRAGMENT_FILES[@]}"
echo "  Status:  ${EXPLAIN_OUT}/status.json"
echo ""
echo "Open in browser: file://$(pwd)/${EXPLAIN_OUT}/index.html"
