#!/bin/bash
# test-compile-deep-dive.sh — plain-bash tests for compile-deep-dive.sh
# Style: test-research-report.sh (FAILED counter, ✓/✗ echo, exit non-zero on failure)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INIT_SCRIPT="$SCRIPT_DIR/init-deep-dive.sh"
COMPILE_SCRIPT="$SCRIPT_DIR/compile-deep-dive.sh"

FAILED=0

run_init() {
  bash "$INIT_SCRIPT" "$@"
}

run_compile() {
  bash "$COMPILE_SCRIPT" "$@"
}

# Stop the current test. Tests run as "( ... ) || FAILED=...", which turns off
# set -e inside them, so every check has to fail explicitly.
fail() {
  echo "  ✗ $1"
  exit 1
}

STATE=".claude/deep-dive.local.md"

# Print the lines between heading $1 and heading $2, without blank lines
between() {
  awk -v a="## $1" -v b="## $2" '$0 == b { exit } on && NF { print } $0 == a { on = 1 }' "$STATE"
}

# Start a deep-dive with every section filled in
run_full() {
  run_init --scope full >/dev/null
  run_compile --tech-stack "STACK" --entry-points "ENTRY" --key-patterns "PATTERNS" \
    --overview "OVERVIEW" --purpose "PURPOSE" --architecture "ARCH" --key-flows "FLOWS" \
    --conventions "CONV" --antipatterns "ANTI" --gotchas "GOTCHAS" \
    --quick-reference "QUICKREF" --agent-notes "NOTES" "$@" >/dev/null
}

# run_planted <target> <script> [args]: run a script after planting a symlink to
# ./victim at <target>.tmp.<PID of that script>, as a hostile project could.
run_planted() {
  bash -c 'ln -s "$PWD/victim" "$1.tmp.$$"; shift; exec bash "$@"' _ "$@"
}

# ---------------------------------------------------------------------------
# Test 1: legacy call — only legacy flags produces no new headings
# ---------------------------------------------------------------------------
echo "Test 1: legacy call produces the 6 legacy headings, no new ones"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_init --scope full >/dev/null
  run_compile \
    --overview "A test repo" \
    --tech-stack "Bash" \
    --entry-points "main.sh" \
    --key-patterns "none" \
    --architecture "| A | B | C |" \
    --conventions "none" \
    --antipatterns "none" \
    --quick-reference "| A | B |" \
    --agent-notes "none" \
    --mark-complete >/dev/null

  STATE=".claude/deep-dive.local.md"
  PASS=true
  for heading in "## Repository Overview" "## Architecture Map" "## Conventions" \
                 "## Anti-Patterns (DO NOT)" "## Key Files Quick Reference" "## Agent Notes"; do
    grep -qF "$heading" "$STATE" || { echo "  ✗ Missing legacy heading: $heading"; PASS=false; }
  done
  for heading in "## Purpose & Use Cases" "## Key Flows" "## Gotchas & Failure Modes"; do
    if grep -qF "$heading" "$STATE"; then
      echo "  ✗ Unexpected new heading present in legacy-only call: $heading"
      PASS=false
    fi
  done
  if grep -q 'phase: "complete"' "$STATE" && [[ "$PASS" == true ]]; then
    echo "  ✓ Legacy call produces exactly the 6 legacy headings and phase=complete"
  else
    [[ "$PASS" == true ]] && echo "  ✗ phase is not complete"
    exit 1
  fi
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 2: new flags produce all 9 headings in documented order
# ---------------------------------------------------------------------------
echo "Test 2: new flags produce 9 headings in documented order"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_init --scope full >/dev/null
  run_compile \
    --overview "A test repo" \
    --architecture "| A | B | C |" \
    --conventions "none" \
    --antipatterns "TODO: fix this" \
    --quick-reference "| A | B |" \
    --agent-notes "none" \
    --purpose "This project does X for Y" \
    --key-flows "1. main.sh:1 -- entry point" \
    --gotchas "Global state in main.sh:1" \
    --mark-complete >/dev/null

  STATE=".claude/deep-dive.local.md"
  LN_OVERVIEW=$(grep -n "^## Repository Overview$" "$STATE" | head -1 | cut -d: -f1)
  LN_PURPOSE=$(grep -n "^## Purpose & Use Cases$" "$STATE" | head -1 | cut -d: -f1)
  LN_ARCH=$(grep -n "^## Architecture Map$" "$STATE" | head -1 | cut -d: -f1)
  LN_FLOWS=$(grep -n "^## Key Flows$" "$STATE" | head -1 | cut -d: -f1)
  LN_CONV=$(grep -n "^## Conventions$" "$STATE" | head -1 | cut -d: -f1)
  LN_ANTI=$(grep -n "^## Anti-Patterns (DO NOT)$" "$STATE" | head -1 | cut -d: -f1)
  LN_GOTCHAS=$(grep -n "^## Gotchas & Failure Modes$" "$STATE" | head -1 | cut -d: -f1)
  LN_QUICKREF=$(grep -n "^## Key Files Quick Reference$" "$STATE" | head -1 | cut -d: -f1)
  LN_NOTES=$(grep -n "^## Agent Notes$" "$STATE" | head -1 | cut -d: -f1)

  if [[ -n "$LN_OVERVIEW" && -n "$LN_PURPOSE" && -n "$LN_ARCH" && -n "$LN_FLOWS" && \
        -n "$LN_CONV" && -n "$LN_ANTI" && -n "$LN_GOTCHAS" && -n "$LN_QUICKREF" && -n "$LN_NOTES" && \
        "$LN_OVERVIEW" -lt "$LN_PURPOSE" && "$LN_PURPOSE" -lt "$LN_ARCH" && \
        "$LN_ARCH" -lt "$LN_FLOWS" && "$LN_FLOWS" -lt "$LN_CONV" && \
        "$LN_CONV" -lt "$LN_ANTI" && "$LN_ANTI" -lt "$LN_GOTCHAS" && \
        "$LN_GOTCHAS" -lt "$LN_QUICKREF" && "$LN_QUICKREF" -lt "$LN_NOTES" ]]; then
    echo "  ✓ All 9 headings present in documented order"
  else
    echo "  ✗ Headings missing or out of order"
    grep -n '^## ' "$STATE"
    exit 1
  fi
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 3: --key-flows with no value exits 1
# ---------------------------------------------------------------------------
echo "Test 3: --key-flows with no value exits 1"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_init --scope full >/dev/null
  if run_compile --key-flows >/dev/null 2>&1; then
    echo "  ✗ compile-deep-dive.sh exited 0 with missing --key-flows argument"
    exit 1
  else
    echo "  ✓ compile-deep-dive.sh exits non-zero with missing --key-flows argument"
  fi
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 4: special characters ($HOME, backticks, quotes) written literally
# ---------------------------------------------------------------------------
echo "Test 4: content with \$HOME, backticks, and quotes is written literally"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_init --scope full >/dev/null
  TRICKY='Contains $HOME and `backticks` and "quotes"'
  run_compile --purpose "$TRICKY" >/dev/null

  STATE=".claude/deep-dive.local.md"
  if grep -qF '$HOME' "$STATE" && grep -qF '`backticks`' "$STATE" && grep -qF '"quotes"' "$STATE"; then
    echo "  ✓ Special characters preserved literally"
  else
    echo "  ✗ Special characters were mangled"
    exit 1
  fi
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 5: empty optional values are accepted; focus_path survives recompiles
# ---------------------------------------------------------------------------
echo "Test 5: empty values accepted, focus_path re-escaped on every compile"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_init --scope focused --focus-path 'src/a b#c\d' >/dev/null
  run_compile --overview "o" --purpose "" --gotchas "" >/dev/null || { echo "  ✗ empty --purpose/--gotchas rejected"; exit 1; }
  run_compile --overview "o2" >/dev/null || { echo "  ✗ second compile failed"; exit 1; }
  LINE=$(grep '^focus_path:' .claude/deep-dive.local.md)
  if [[ "$LINE" != 'focus_path: "src/a b#c\\d"' ]]; then
    echo "  ✗ focus_path changed across compiles: $LINE"; exit 1
  fi
  echo "  ✓ empty values accepted; focus_path stays quoted and escaped once"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 6: --mark-complete alone changes only the frontmatter
# ---------------------------------------------------------------------------
echo "Test 6: --mark-complete alone changes only the frontmatter"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_full
  grep -q '^phase: "compilation"$' "$STATE" || fail "setup: phase should be compilation"
  BEFORE=$(awk 'f > 1; /^---$/ { f++ }' "$STATE")
  GENERATED=$(grep '^generated:' "$STATE")
  # A later clock, so that a rewritten timestamp can't look unchanged
  mkdir bin
  printf '#!/bin/bash\necho 2030-01-01T00:00:00Z\n' > bin/date
  chmod +x bin/date
  PATH="$PWD/bin:$PATH" run_compile --mark-complete >/dev/null || fail "--mark-complete failed"
  [[ "$(awk 'f > 1; /^---$/ { f++ }' "$STATE")" == "$BEFORE" ]] || fail "the body changed"
  grep -q '^phase: "complete"$' "$STATE" || fail "phase is not complete"
  [[ $(grep -c '^    status: "complete"$' "$STATE") -eq 3 ]] || fail "phase statuses are not complete"
  [[ "$(grep '^generated:' "$STATE")" == "$GENERATED" ]] || fail "generated changed without new content"
  echo "  ✓ findings kept, phase and statuses complete"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 7: --mark-complete is refused while sections are placeholders
# ---------------------------------------------------------------------------
echo "Test 7: --mark-complete is refused while sections are placeholders"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_init --scope full >/dev/null
  BEFORE=$(cat "$STATE")
  if ERR=$(run_compile --mark-complete 2>&1); then fail "a freshly initialized file was marked complete"; fi
  [[ "$(cat "$STATE")" == "$BEFORE" ]] || fail "refused run changed the file"
  for section in "Repository Overview" "Architecture Map" "Conventions" "Anti-Patterns (DO NOT)" "Key Files Quick Reference"; do
    grep -qF -- "- $section" <<< "$ERR" || fail "error does not name $section"
  done
  if ERR=$(run_compile --overview o --architecture a --conventions c --antipatterns x --mark-complete 2>&1); then
    fail "marked complete without a quick reference"
  fi
  grep -qF -- "- Key Files Quick Reference" <<< "$ERR" || fail "error does not name the missing section"
  if grep -qF -- "- Conventions" <<< "$ERR"; then fail "error names a section that has content"; fi
  echo "  ✓ refused, names the empty sections, file untouched"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 8: a partial update keeps every other section
# ---------------------------------------------------------------------------
echo "Test 8: a partial update keeps every other section"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_full
  run_compile --conventions "CONV2" >/dev/null || fail "partial update failed"
  for word in STACK ENTRY PATTERNS OVERVIEW PURPOSE ARCH FLOWS CONV2 ANTI GOTCHAS QUICKREF NOTES; do
    grep -qw "$word" "$STATE" || fail "lost $word"
  done
  if grep -qx "CONV" "$STATE"; then fail "old conventions still present"; fi
  [[ "$(between "Agent Notes" "Exploration Log")" == $'NOTES\n---' ]] || fail "agent notes or log separator damaged"
  run_compile --agent-notes "NOTES2" >/dev/null || fail "agent notes update failed"
  [[ "$(between "Agent Notes" "Exploration Log")" == $'NOTES2\n---' ]] || fail "log separator lost on agent notes update"
  echo "  ✓ only the given section changed"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 9: overview parts update independently
# ---------------------------------------------------------------------------
echo "Test 9: overview parts update independently"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_full
  run_compile --entry-points $'ENTRY2\n\n- nested' >/dev/null || fail "update failed"
  run_compile --tech-stack "STACK2" >/dev/null || fail "update failed"
  EXPECTED=$'- **Tech Stack**: STACK2\n- **Entry Points**: ENTRY2\n  - nested\n- **Key Patterns**: PATTERNS\nOVERVIEW'
  [[ "$(between "Repository Overview" "Purpose & Use Cases")" == "$EXPECTED" ]] || fail "bullets wrong: $(between "Repository Overview" "Purpose & Use Cases")"
  run_compile --overview $'  OVERVIEW2\nsecond line' >/dev/null || fail "update failed"
  run_compile --key-patterns "PATTERNS2" >/dev/null || fail "update failed"
  EXPECTED=$'- **Tech Stack**: STACK2\n- **Entry Points**: ENTRY2\n  - nested\n- **Key Patterns**: PATTERNS2\nOVERVIEW2\nsecond line'
  [[ "$(between "Repository Overview" "Purpose & Use Cases")" == "$EXPECTED" ]] || fail "overview wrong: $(between "Repository Overview" "Purpose & Use Cases")"
  echo "  ✓ bullets and text are merged, multi-line values stay whole"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 10: inner headings and user-added text survive later updates
# ---------------------------------------------------------------------------
echo "Test 10: inner headings and user-added text survive later updates"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_full --mark-complete
  run_compile --key-flows $'flow intro\n## Inner heading\ninner text\n## Conventions\ncopied heading' >/dev/null || fail "update failed"
  printf '\n## My own notes\nuser text\n' >> "$STATE"
  run_compile --conventions "CONV2" >/dev/null || fail "second update failed"
  [[ "$(between "Key Flows" "Conventions")" == $'flow intro\n## Inner heading\ninner text\n ## Conventions\ncopied heading' ]] || fail "inner headings lost"
  [[ "$(between "Conventions" "Anti-Patterns (DO NOT)")" == "CONV2" ]] || fail "conventions not updated in place"
  grep -qx "user text" "$STATE" || fail "user-added text lost"
  # Replacing such a section must remove all of it, and starting with a heading
  # must not make it look empty
  run_compile --key-flows "flow 2" --architecture $'## Layers\nlayer text' >/dev/null || fail "replace failed"
  [[ "$(between "Key Flows" "Conventions")" == "flow 2" ]] || fail "old key flows left behind"
  run_compile --mark-complete >/dev/null 2>&1 || fail "section starting with a heading treated as empty"
  echo "  ✓ nothing after an inner heading is dropped"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 11: --<section>-file works for every section, content is literal
# ---------------------------------------------------------------------------
echo "Test 11: --<section>-file works for every section, content is literal"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_init --scope full >/dev/null
  ARGS=()
  for name in overview tech-stack entry-points key-patterns architecture conventions \
              antipatterns quick-reference agent-notes purpose key-flows gotchas; do
    printf '%s\n' "$name: \`touch pwned\` \$(touch pwned) \"q\" it's \\n \\\\ &" > "$name.md"
    ARGS+=("--$name-file" "$name.md")
  done
  run_compile "${ARGS[@]}" --mark-complete >/dev/null || fail "compile from files failed"
  for name in overview tech-stack entry-points key-patterns architecture conventions \
              antipatterns quick-reference agent-notes purpose key-flows gotchas; do
    grep -qF -- "$(cat "$name.md")" "$STATE" || fail "$name content missing or changed"
  done
  [[ ! -e pwned ]] || fail "content was executed"
  echo "  ✓ all 12 file flags write their file literally"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 12: bad input changes nothing
# ---------------------------------------------------------------------------
echo "Test 12: bad input changes nothing"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_full
  BEFORE=$(cat "$STATE")
  if run_compile --gotchas new --overview-file missing.md >/dev/null 2>&1; then fail "missing file accepted"; fi
  if run_compile --gotchas new --overview-file .claude >/dev/null 2>&1; then fail "directory accepted"; fi
  if run_compile --gotchas new --overview-file >/dev/null 2>&1; then fail "missing path accepted"; fi
  echo x > x.md
  if run_compile --gotchas new --gotchas-file x.md >/dev/null 2>&1; then fail "section given twice accepted"; fi
  : > empty.md
  ERR=$(run_compile --gotchas-file empty.md 2>&1 >/dev/null) || fail "empty file rejected"
  [[ "$ERR" == *"empty.md is empty"* ]] || fail "no warning for an empty file"
  [[ "$(cat "$STATE")" == "$BEFORE" ]] || fail "file changed"
  printf '\n## Conventions\nsecond copy\n' >> "$STATE"
  BEFORE=$(cat "$STATE")
  if run_compile --conventions new >/dev/null 2>&1; then fail "ambiguous duplicate heading accepted"; fi
  [[ "$(cat "$STATE")" == "$BEFORE" ]] || fail "file with duplicate heading changed"
  echo "  ✓ rejected or ignored, file untouched"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 13: an interrupted write leaves the old file and no temp file
# ---------------------------------------------------------------------------
echo "Test 13: an interrupted write leaves the old file and no temp file"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_full
  BEFORE=$(cat "$STATE")
  mkdir bin
  printf '#!/bin/bash\nkill -TERM $PPID\nsleep 1\nexit 1\n' > bin/mv
  chmod +x bin/mv
  if PATH="$PWD/bin:$PATH" run_compile --gotchas new >/dev/null 2>&1; then fail "killed compile exited 0"; fi
  if PATH="$PWD/bin:$PATH" run_init >/dev/null 2>&1; then fail "killed init exited 0"; fi
  [[ "$(cat "$STATE")" == "$BEFORE" ]] || fail "file changed"
  [[ -z "$(find .claude -name '*.tmp.*')" ]] || fail "temp file left behind"
  echo "  ✓ old file intact"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 14: init always archives, even twice in the same second
# ---------------------------------------------------------------------------
echo "Test 14: init always archives, even twice in the same second"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  mkdir bin
  printf '#!/bin/bash\ncase "$*" in *%%Y%%m%%d%%H%%M%%S*) echo 20260101120000 ;; *) exec /bin/date "$@" ;; esac\n' > bin/date
  chmod +x bin/date
  run_full --mark-complete
  FIRST=$(cat "$STATE")
  PATH="$PWD/bin:$PATH" run_init >/dev/null || fail "second init failed"
  run_compile --overview "SECOND RUN" >/dev/null || fail "compile failed"
  SECOND=$(cat "$STATE")
  PATH="$PWD/bin:$PATH" run_init --refresh >/dev/null || fail "refresh failed"
  [[ "$(cat "$STATE.bak.20260101120000" 2>/dev/null)" == "$FIRST" ]] || fail "completed file not archived without --refresh"
  [[ "$(cat "$STATE.bak.20260101120000-2" 2>/dev/null)" == "$SECOND" ]] || fail "second archive missing or overwrote the first"
  grep -q '^phase: "initializing"$' "$STATE" || fail "new file not initialized"
  echo "  ✓ both earlier files archived under their own names"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 15: the focus path reaches the frontmatter and body, and survives compiles
# ---------------------------------------------------------------------------
echo "Test 15: the focus path reaches the frontmatter and body, and survives compiles"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  if run_init --scope focused >/dev/null 2>&1; then fail "focused scope accepted without a path"; fi
  run_init --scope focused --focus-path $'src/"a" \\b\n## Conventions' >/dev/null || fail "init failed"
  check_focus() {
    grep -qx 'scope: focused' "$STATE" || fail "$1: scope lost"
    grep -qxF 'focus_path: "src/\"a\" \\b\n## Conventions"' "$STATE" || fail "$1: frontmatter wrong: $(grep '^focus_path:' "$STATE")"
    grep -qxF '> Focus: src/"a" \b ## Conventions' "$STATE" || fail "$1: body wrong: $(grep '^> Focus:' "$STATE")"
  }
  check_focus init
  grep -qxF -- '- Focus Path: src/"a" \b ## Conventions' "$STATE" || fail "focus path missing from the log"
  run_compile --overview o >/dev/null || fail "compile failed"
  run_compile --conventions c >/dev/null || fail "compile failed"
  check_focus compile
  run_init --scope full >/dev/null || fail "full init failed"
  grep -qx 'focus_path: null' "$STATE" || fail "full scope should have a null focus path"
  if grep -q '^> Focus:' "$STATE"; then fail "full scope should not print a focus line"; fi
  echo "  ✓ focus path kept"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 16: a planted link can't send a write outside the project
# ---------------------------------------------------------------------------
echo "Test 16: a planted link can't send a write outside the project"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  echo precious > victim
  mkdir .claude bin
  run_planted "$STATE" "$INIT_SCRIPT" >/dev/null || fail "init failed"
  [[ "$(cat victim)" == precious ]] || fail "init wrote through a temp-file link"
  [[ ! -L "$STATE" ]] || fail "init left a link in place of the file"
  run_planted "$STATE" "$COMPILE_SCRIPT" --overview o >/dev/null || fail "compile failed"
  [[ "$(cat victim)" == precious && ! -L "$STATE" ]] || fail "compile wrote through a temp-file link"
  # The archive name is a timestamp, so it can be guessed too
  printf '#!/bin/bash\necho 20260101120000\n' > bin/date
  chmod +x bin/date
  ln -s "$PWD/new-file" "$STATE.bak.20260101120000"
  PATH="$PWD/bin:$PATH" run_init >/dev/null 2>&1 || fail "second init failed"
  [[ ! -e new-file ]] || fail "init wrote the archive through a link"
  grep -qx o "$STATE.bak.20260101120000-2" || fail "old file not archived under a free name"
  # mv into a linked directory would also leave the project
  rm "$STATE"; mkdir outside; ln -s "$PWD/outside" "$STATE"
  if run_init >/dev/null 2>&1; then fail "init accepted a link to a directory"; fi
  [[ -z "$(ls -A outside)" ]] || fail "init wrote into a linked directory"
  echo "  ✓ link targets untouched"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 17: the file keeps its permissions
# ---------------------------------------------------------------------------
echo "Test 17: the file keeps its permissions"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  mode() { ls -l "$STATE" | cut -c1-10; }
  (umask 022; run_init >/dev/null)
  [[ "$(mode)" == "-rw-r--r--" ]] || fail "new file has mode $(mode)"
  chmod 600 "$STATE"
  (umask 022; run_compile --overview o >/dev/null)
  [[ "$(mode)" == "-rw-------" ]] || fail "private file became $(mode)"
  echo "  ✓ normal mode when new, unchanged afterwards"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 18: control characters in the focus path stay inside valid YAML
# ---------------------------------------------------------------------------
echo "Test 18: control characters in the focus path stay inside valid YAML"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  run_init --scope focused --focus-path $'修正/a\tb\033[31m\rc' >/dev/null || fail "init failed"
  grep -qxF 'focus_path: "修正/a\tb\u001b[31m\u000dc"' "$STATE" || fail "frontmatter wrong: $(grep '^focus_path:' "$STATE" | cat -v)"
  grep -qxF '> Focus: 修正/a b [31m c' "$STATE" || fail "body wrong: $(grep '^> Focus:' "$STATE" | cat -v)"
  echo "  ✓ escaped in the frontmatter, blanked in the body"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 19: init drops the unused fields and ignores their old flags
# ---------------------------------------------------------------------------
echo "Test 19: init drops the unused fields and ignores their old flags"
SANDBOX=$(mktemp -d)
(cd "$SANDBOX"
  OUT=$(run_init --agent-count 8 --refresh --scope focused --focus-path src 2>err) || fail "old flags rejected"
  [[ $(grep -c 'was ignored' err) -eq 2 ]] || fail "expected two warnings: $(cat err)"
  grep -qx 'focus_path: "src"' "$STATE" || fail "a later flag was swallowed"
  run_init --agent-count --scope focused --focus-path lib >/dev/null 2>&1 || fail "missing number rejected"
  grep -qx 'focus_path: "lib"' "$STATE" || fail "--agent-count swallowed the next flag"
  if grep -qE 'agent_count|expires_hint|Parallel Agents' "$STATE"; then fail "unused fields still written"; fi
  if grep -qE 'Next Step|Agent Count' <<< "$OUT"; then fail "misleading output: $OUT"; fi
  echo "  ✓ accepted, warned about, without effect"
) || FAILED=$((FAILED + 1))
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo "============================================"
if [[ "$FAILED" -eq 0 ]]; then
  echo "✓ All tests passed"
  exit 0
else
  echo "✗ Failed tests: $FAILED"
  exit 1
fi
