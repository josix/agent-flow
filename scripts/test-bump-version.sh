#!/bin/bash
# test-bump-version.sh - Tests for bump-version.sh, in a throwaway repository
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
FAILED=0
ok() { echo "  ✓ $1"; }
miss() { echo "  ✗ $1"; FAILED=$((FAILED + 1)); }
has() { if grep -qF -- "$2" <<< "$3"; then ok "$1"; else miss "$1: '$2' not in: $3"; fi; }
hasnt() { if grep -qF -- "$2" <<< "$3"; then miss "$1: '$2' is in: $3"; else ok "$1"; fi; }

REPO=$(mktemp -d)
trap 'rm -rf "$REPO"' EXIT
mkdir -p "$REPO/scripts" "$REPO/.claude-plugin" "$REPO/docs"
echo "**Version**: 0.0.0" > "$REPO/docs/index.md"
cp "$SCRIPT_DIR/bump-version.sh" "$REPO/scripts/"
g() { git -C "$REPO" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
set_version() {
  printf '{\n  "name": "agent-flow",\n  "version": "%s"\n}\n' "$1" > "$REPO/.claude-plugin/plugin.json"
  printf '{\n  "plugins": [{ "name": "agent-flow", "version": "%s" }]\n}\n' "$1" > "$REPO/.claude-plugin/marketplace.json"
}
commit() { g add -A; g commit -q --allow-empty -m "$1"; }

g init -q
g config user.name t
g config user.email t@example.com
g config commit.gpgsign false
set_version 1.0.0; commit "chore: bump version to 1.0.0"; g tag v1.0.0
commit "feat: shipped in 1.1.0"
set_version 1.1.0; commit "chore: bump version to 1.1.0"   # released without a tag
commit "fix: new since 1.1.0"
g checkout -q -b topic; commit "feat: from a branch"; g checkout -q -
g merge -q --no-ff -m "Merge pull request #1 from x/topic" topic

echo "Test 1: dry run lists only the commits since the last release and changes nothing"
OUT=$(bash "$REPO/scripts/bump-version.sh" --minor --dry-run)
has "lists a new commit" "fix: new since 1.1.0" "$OUT"
hasnt "leaves out the untagged release's commits" "shipped in 1.1.0" "$OUT"
if [[ -z "$(g status --porcelain)" ]]; then ok "no file changed"; else miss "dry run changed files"; fi

echo "Test 2: the changelog holds only new entries"
bash "$REPO/scripts/bump-version.sh" --minor > /dev/null
LOG=$(cat "$REPO/CHANGELOG.md")
has "fix entry" "- new since 1.1.0" "$LOG"
has "entry from a merged branch" "- from a branch" "$LOG"
hasnt "no entry of the previous release" "shipped in 1.1.0" "$LOG"
hasnt "no merge commit" "Merge pull request" "$LOG"
has "marketplace version" '1.2.0' "$(cat "$REPO/.claude-plugin/marketplace.json")"

echo "Test 3: a second bump before committing still finds the range"
if bash "$REPO/scripts/bump-version.sh" --patch > /dev/null; then ok "bump from an uncommitted version"; else miss "bump from an uncommitted version"; fi

echo "Test 4: the release commit names no model"
g checkout -q -- .; g clean -fdq
bash "$REPO/scripts/bump-version.sh" --minor --commit > /dev/null
MESSAGE=$(g log -1 --format=%B)
has "commit subject" "chore: bump version to 1.2.0" "$MESSAGE"
hasnt "no co-author line" "Co-Authored-By" "$MESSAGE"

echo "Test 5: an unknown release commit stops the bump before any file changes"
printf '{"name":"agent-flow","version":"1.2.0"}\n' > "$REPO/.claude-plugin/plugin.json"
g checkout -q --orphan reformatted; commit "one"
if bash "$REPO/scripts/bump-version.sh" > /dev/null 2>&1; then miss "must fail"; else ok "fails"; fi
if [[ -z "$(g status --porcelain)" ]]; then ok "no file changed"; else miss "files changed"; fi

if [[ "$FAILED" -eq 0 ]]; then echo "✓ All tests passed"; else echo "✗ Failed tests: $FAILED"; exit 1; fi
