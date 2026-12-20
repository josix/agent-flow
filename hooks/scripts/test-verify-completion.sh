#!/bin/bash
# test-verify-completion.sh — plain-bash tests for verify-completion.sh Stop hook
# Style: scripts/test-ensure-gitignore.sh (FAILED counter, ✓/✗ echo, exit non-zero on failure)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/verify-completion.sh"

FAILED=0

run_hook() {
  # $1 = stdin payload, $2 = project dir
  echo "$1" | CLAUDE_PROJECT_DIR="$2" bash "$HOOK" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# Test 1: stop_hook_active passthrough (anti-loop guard)
# ---------------------------------------------------------------------------
echo "Test 1: stop_hook_active passthrough"
SANDBOX=$(mktemp -d)
OUTPUT=$(run_hook '{"stop_hook_active": true}' "$SANDBOX")
if [[ -z "$OUTPUT" ]]; then
  echo "  ✓ silent allow"
else
  echo "  ✗ unexpected output: $OUTPUT"
  FAILED=$((FAILED+1))
fi
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 2: Bypass file with quotes/backslash — JSON stays valid, only line 1 used
# ---------------------------------------------------------------------------
echo "Test 2: Bypass file with quotes and backslash"
SANDBOX=$(mktemp -d)
mkdir -p "$SANDBOX/.claude"
printf '%s\n%s\n' 'he said "boom" \ slash' 'second line' > "$SANDBOX/.claude/skip-test-verification"
OUTPUT=$(run_hook '{}' "$SANDBOX")
REASON=$(echo "$OUTPUT" | jq -r '.systemMessage' 2>/dev/null || echo "")
if echo "$OUTPUT" | jq -e . >/dev/null 2>&1 \
  && [[ "$(echo "$OUTPUT" | jq -r '.decision // "none"')" == "none" ]] \
  && [[ "$REASON" == *boom* ]] \
  && [[ "$REASON" != *"second line"* ]]; then
  echo "  ✓ valid JSON, no block, message has line 1 only"
else
  echo "  ✗ unexpected output: $OUTPUT"
  FAILED=$((FAILED+1))
fi
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 3: Collection-error message with embedded quotes — no JSON injection
# ---------------------------------------------------------------------------
echo "Test 3: Collection error with embedded quotes"
SANDBOX=$(mktemp -d)
mkdir -p "$SANDBOX/.claude"
: > "$SANDBOX/pyproject.toml"
printf '# no known failures\n' > "$SANDBOX/.claude/known-test-failures"
cat > "$SANDBOX/.claude/test-command" << 'EOF'
echo 'ImportError: evil "quote"'; false
EOF
OUTPUT=$(run_hook '{}' "$SANDBOX")
REASON=$(echo "$OUTPUT" | jq -r '.reason' 2>/dev/null || echo "")
if echo "$OUTPUT" | jq -e . >/dev/null 2>&1 \
  && [[ "$(echo "$OUTPUT" | jq -r '.decision')" == "block" ]] \
  && [[ "$REASON" == *'evil "quote"'* ]]; then
  echo "  ✓ valid JSON, decision=block, reason carries quoted error verbatim"
else
  echo "  ✗ unexpected output: $OUTPUT"
  FAILED=$((FAILED+1))
fi
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 4: New-failure test name with embedded quotes — no JSON injection
# ---------------------------------------------------------------------------
echo "Test 4: New failure name with embedded quotes"
SANDBOX=$(mktemp -d)
mkdir -p "$SANDBOX/.claude"
: > "$SANDBOX/pyproject.toml"
printf '# no known failures\n' > "$SANDBOX/.claude/known-test-failures"
cat > "$SANDBOX/.claude/test-command" << 'EOF'
printf 'FAILED tests/test_a.py::test_evil_"q"\n'; false
EOF
OUTPUT=$(run_hook '{}' "$SANDBOX")
REASON=$(echo "$OUTPUT" | jq -r '.reason' 2>/dev/null || echo "")
if echo "$OUTPUT" | jq -e . >/dev/null 2>&1 \
  && [[ "$(echo "$OUTPUT" | jq -r '.decision')" == "block" ]] \
  && [[ "$REASON" == *'tests/test_a.py::test_evil_"q"'* ]]; then
  echo "  ✓ valid JSON, decision=block, reason carries quoted test name verbatim"
else
  echo "  ✗ unexpected output: $OUTPUT"
  FAILED=$((FAILED+1))
fi
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 5: Failed cd → block (not silent approve)
# ---------------------------------------------------------------------------
echo "Test 5: Failed cd blocks instead of silently approving"
SANDBOX=$(mktemp -d)
: > "$SANDBOX/pyproject.toml"
OUTPUT=$(
  # shellcheck disable=SC2317  # invoked indirectly: exported into the child hook bash
  cd() { return 1; }
  export -f cd
  echo '{}' | CLAUDE_PROJECT_DIR="$SANDBOX" bash "$HOOK" 2>/dev/null || true
)
DECISION=$(echo "$OUTPUT" | jq -r '.decision' 2>/dev/null || echo "")
if echo "$OUTPUT" | jq -e . >/dev/null 2>&1 && [[ "$DECISION" == "block" ]]; then
  echo "  ✓ valid JSON with decision=block on cd failure"
elif [[ -z "$OUTPUT" ]]; then
  # Exported-function cd override did not take effect in this bash; skip.
  echo "  ⚠ skipped (cd override not effective in this environment)"
else
  echo "  ✗ unexpected output: $OUTPUT"
  FAILED=$((FAILED+1))
fi
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 6: Happy path — empty project dir approves
# ---------------------------------------------------------------------------
echo "Test 6: Happy path (empty project dir)"
SANDBOX=$(mktemp -d)
OUTPUT=$(run_hook '{}' "$SANDBOX")
if [[ -z "$OUTPUT" ]]; then
  echo "  ✓ silent allow"
else
  echo "  ✗ unexpected output: $OUTPUT"
  FAILED=$((FAILED+1))
fi
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 7: Clean git repo skips verification entirely (no test run)
# ---------------------------------------------------------------------------
echo "Test 7: Clean git repo short-circuits"
SANDBOX=$(mktemp -d)
mkdir -p "$SANDBOX/.claude"
: > "$SANDBOX/pyproject.toml"
printf 'touch ran-marker; false\n' > "$SANDBOX/.claude/test-command"
git -C "$SANDBOX" init -q && git -C "$SANDBOX" add -A \
  && git -C "$SANDBOX" -c user.email=t@t -c user.name=t commit -qm init
OUTPUT=$(run_hook '{}' "$SANDBOX")
if [[ -z "$OUTPUT" && ! -e "$SANDBOX/ran-marker" ]]; then
  echo "  ✓ no output and test command never ran"
else
  echo "  ✗ unexpected output: $OUTPUT"
  FAILED=$((FAILED+1))
fi
echo

# ---------------------------------------------------------------------------
# Test 8: Pass cache — second Stop with the same diff does not re-run tests
# ---------------------------------------------------------------------------
echo "Test 8: Pass cache skips re-run for unchanged diff"
COUNTER=$(mktemp)  # outside the repo so it does not change the fingerprint
printf 'echo run >> %s; true\n' "$COUNTER" > "$SANDBOX/.claude/test-command"
echo "x = 1" > "$SANDBOX/mod.py"
run_hook '{}' "$SANDBOX" >/dev/null
run_hook '{}' "$SANDBOX" >/dev/null
RUNS=$(wc -l < "$COUNTER" 2>/dev/null | tr -d ' ')
echo "x = 2" > "$SANDBOX/mod.py"
run_hook '{}' "$SANDBOX" >/dev/null
RUNS2=$(wc -l < "$COUNTER" 2>/dev/null | tr -d ' ')
if [[ "$RUNS" == "1" && "$RUNS2" == "2" ]]; then
  echo "  ✓ ran once for identical diff, re-ran after change"
else
  echo "  ✗ run counts: $RUNS then $RUNS2 (expected 1 then 2)"
  FAILED=$((FAILED+1))
fi
rm -rf "$SANDBOX" "$COUNTER"
echo

# ---------------------------------------------------------------------------
# Test 9: A new directory holding only docs does not trigger a test run
# ---------------------------------------------------------------------------
echo "Test 9: New docs-only directory skips verification"
SANDBOX=$(mktemp -d)
mkdir -p "$SANDBOX/.claude"
: > "$SANDBOX/pyproject.toml"
printf 'touch ran-marker; false\n' > "$SANDBOX/.claude/test-command"
git -C "$SANDBOX" init -q && git -C "$SANDBOX" add -A \
  && git -C "$SANDBOX" -c user.email=t@t -c user.name=t commit -qm init
mkdir -p "$SANDBOX/notes" && echo "# hi" > "$SANDBOX/notes/a.md"
OUTPUT=$(run_hook '{}' "$SANDBOX")
if [[ -z "$OUTPUT" && ! -e "$SANDBOX/ran-marker" ]]; then
  echo "  ✓ no test run for an untracked dir of .md files"
else
  echo "  ✗ unexpected output or test run: $OUTPUT"
  FAILED=$((FAILED+1))
fi
rm -rf "$SANDBOX"
echo

# ---------------------------------------------------------------------------
# Test 10: Empty/comment-only .claude/test-command falls back to the defaults
# ---------------------------------------------------------------------------
echo "Test 10: Comment-only test-command falls back to bare pytest"
SANDBOX=$(mktemp -d)
FAKEBIN=$(mktemp -d)
MARK=$(mktemp)
mkdir -p "$SANDBOX/.claude" "$SANDBOX/tests"
: > "$SANDBOX/pyproject.toml"
printf '# nothing here\n\n   # indented comment\n' > "$SANDBOX/.claude/test-command"
printf '#!/bin/sh\necho ran > %s\nexit 0\n' "$MARK" > "$FAKEBIN/pytest" && chmod +x "$FAKEBIN/pytest"
: > "$MARK"
echo "{}" | PATH="$FAKEBIN:$PATH" CLAUDE_PROJECT_DIR="$SANDBOX" bash "$HOOK" >/dev/null 2>&1 || true
if [[ -s "$MARK" ]]; then
  echo "  ✓ fell through to pytest"
else
  echo "  ✗ no tests ran with a comment-only test-command"
  FAILED=$((FAILED+1))
fi
rm -rf "$SANDBOX" "$FAKEBIN" "$MARK"
echo

# ---------------------------------------------------------------------------
# Shared helpers for the tests below
# ---------------------------------------------------------------------------
BASELINE="$SCRIPT_DIR/../../scripts/record-session-baseline.sh"
TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
export CLAUDE_PLUGIN_DATA="$TMP/plugin-data"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

check() {
  # $1 = description, $2 = expected: silent | block | notice, $3 = hook output, $4 = text the reason must contain
  local got=silent
  [[ -n "$3" ]] && got=$(jq -r '.decision // "notice"' <<<"$3" 2>/dev/null || echo invalid)
  if [[ "$got" == "$2" && "$(jq -r '.reason // ""' <<<"${3:-null}")" == *"${4:-}"* ]]; then
    echo "  ✓ $1"
  else
    echo "  ✗ $1 (expected $2, got: ${3:-silent})"
    FAILED=$((FAILED+1))
  fi
}
new_repo() {
  # $1 = dir. The test command fails exactly when a file named "broken" exists.
  mkdir -p "$1/.claude"
  : > "$1/pyproject.toml"
  echo 'test ! -e broken' > "$1/.claude/test-command"
  echo '.claude/' > "$1/.gitignore"
  git -C "$1" init -q && git -C "$1" add -A && git -C "$1" commit -qm init
}
commit_all() { git -C "$1" add -A && git -C "$1" commit -qm "${2:-change}"; }
start_session() { echo '{"session_id":"s1"}' | CLAUDE_PROJECT_DIR="$1" bash "$BASELINE"; }

# ---------------------------------------------------------------------------
echo "Test 11: Entered worktree and project directory are both verified"
R="$TMP/wt-main"; new_repo "$R"
git -C "$R" worktree add -q "$R/.claude/worktrees/w" -b w
W="$R/.claude/worktrees/w"
PAYLOAD="{\"cwd\":\"$W\"}"
check "both clean" silent "$(run_hook "$PAYLOAD" "$R")"
touch "$W/broken"
check "failing worktree blocks, using the project's test-command" block "$(run_hook "$PAYLOAD" "$R")" "In worktree $W"
mkdir -p "$W/sub"
check "cwd in a worktree subdirectory blocks too" block "$(run_hook "{\"cwd\":\"$W/sub\"}" "$R")"
rm "$W/broken"; touch "$R/broken"
check "failing project dir still blocks from inside a clean worktree" block "$(run_hook "$PAYLOAD" "$R")"
rm "$R/broken"
new_repo "$TMP/unrelated"; touch "$TMP/unrelated/broken"
check "an unrelated repo in cwd is not verified" silent "$(run_hook "{\"cwd\":\"$TMP/unrelated\"}" "$R")"
echo "echo run >> $TMP/two-roots" > "$R/.claude/test-command"; echo 1 > "$R/a.py"; echo 2 > "$W/a.py"
for _ in 1 2 3; do run_hook "$PAYLOAD" "$R" >/dev/null; done
N=$(wc -l < "$TMP/two-roots" | tr -d ' ')
if [[ "$N" == 2 ]]; then echo "  ✓ the pass cache remembers both roots"; else echo "  ✗ three stops ran the tests $N times (expected once per root)"; FAILED=$((FAILED+1)); fi
echo

echo "Test 12: Monorepo package stays the same package in the worktree"
R="$TMP/mono"; mkdir -p "$R/pkg"; git -C "$R" init -q
mkdir -p "$R/pkg/.claude"; : > "$R/pkg/pyproject.toml"; echo '.claude/' > "$R/.gitignore"
echo 'test ! -e broken' > "$R/pkg/.claude/test-command"
commit_all "$R" init; git -C "$R" worktree add -q "$TMP/mono-w" -b w
touch "$TMP/mono-w/pkg/broken"
check "broken package in the worktree blocks" block "$(run_hook "{\"cwd\":\"$TMP/mono-w\"}" "$R/pkg")" "$TMP/mono-w/pkg"
rm "$TMP/mono-w/pkg/broken"; touch "$TMP/mono-w/broken"
check "a change outside the package is ignored" silent "$(run_hook "{\"cwd\":\"$TMP/mono-w\"}" "$R/pkg")"
echo

echo "Test 13: Waits only for running workflow, subagent and teammate tasks"
R="$TMP/bg"; new_repo "$R"; touch "$R/broken"
task() { jq -cn --arg t "$1" --arg s "$2" '{background_tasks: [{type: "shell", status: "running"}, {type: $t, status: $s}]}'; }
for t in workflow subagent teammate; do
  check "running $t defers" silent "$(run_hook "$(task "$t" running)" "$R")"
done
for t in shell monitor "cloud session" "MCP task"; do
  check "running $t does not defer" block "$(run_hook "$(task "$t" running)" "$R")"
done
check "finished subagent does not defer" block "$(run_hook "$(task subagent completed)" "$R")"
check "an empty payload does not defer" block "$(run_hook '' "$R")"
check "malformed background_tasks does not defer" block "$(run_hook '{"background_tasks":"subagent"}' "$R")"
[[ ! -e "$R/.claude/.verify-completion-pass" ]] || { echo "  ✗ deferring wrote the pass cache"; FAILED=$((FAILED+1)); }
echo

echo "Test 14: New commits since session start are verified"
R="$TMP/commits"; new_repo "$R"
git init -q --bare "$TMP/origin.git"; git -C "$R" remote add origin "$TMP/origin.git"
git -C "$R" checkout -q -b old; touch "$R/broken"; commit_all "$R" old-broken; git -C "$R" checkout -q -
S1='{"session_id":"s1"}'
OUT=$(start_session "$R" 2>&1 || true)
check "baseline hook is silent" silent "$OUT"
[[ -z "$(git -C "$R" status --porcelain --ignored | grep -v '\.claude/' || true)" ]] || { echo "  ✗ baseline added files to the repo"; FAILED=$((FAILED+1)); }
check "no new commits: silent" silent "$(run_hook "$S1" "$R")"
git -C "$R" checkout -q old
check "a commit from before the session is not new" silent "$(run_hook "$S1" "$R")"
git -C "$R" checkout -q -; git -C "$R" checkout -q -b feat
touch "$R/broken"; commit_all "$R" broken
check "committing failing code blocks" block "$(run_hook "$S1" "$R")"
start_session "$R" 2>/dev/null || true
check "still blocks after resume/compaction re-fires SessionStart" block "$(run_hook "$S1" "$R")"
check "without a baseline only uncommitted changes count" silent "$(run_hook '{"session_id":"other"}' "$R")"
git -C "$R" push -q origin feat
check "committing and pushing failing code still blocks" block "$(run_hook "$S1" "$R")"
git -C "$R" rm -q broken; echo x > "$R/a.md"; git -C "$R" add a.md; git -C "$R" commit -qm fix; run_hook "$S1" "$R" >/dev/null
git -C "$R" push -q origin feat; S1='{"session_id":"s2"}'; echo "$S1" | CLAUDE_PROJECT_DIR="$R" bash "$BASELINE"
echo 'touch ran-marker; false' > "$R/.claude/test-command"; echo y > "$R/a.md"; commit_all "$R" docs
check "a docs-only commit needs no test run" silent "$(run_hook "$S1" "$R")"
S1='{"session_id":"s1"}'
git clone -q "$TMP/origin.git" "$TMP/clone" 2>/dev/null; R="$TMP/clone"; mkdir -p "$R/.claude"; echo false > "$R/.claude/test-command"
start_session "$R"; git -C "$R" checkout -q feat
check "a remote branch that existed at session start is not new" silent "$(run_hook "$S1" "$R")"
R="$TMP/late"; mkdir "$R"; start_session "$R"; new_repo "$R"; touch "$R/broken"; commit_all "$R"
check "commits in a repo created during the session are new" block "$(run_hook "$S1" "$R")"
start_session "$R"
check "and stay new after resume" block "$(run_hook "$S1" "$R")"
R="$TMP/shim"; new_repo "$R"; start_session "$R"; echo false > "$R/.claude/test-command"; mkdir "$TMP/shim-bin"
printf '#!/bin/sh\n[ "$1" = rev-list ] && exit 128\nexec "%s" "$@"\n' "$(command -v git)" > "$TMP/shim-bin/git"; chmod +x "$TMP/shim-bin/git"
check "working git: no new commits" silent "$(run_hook "$S1" "$R")"
check "when git can't list commits, verify" block "$(PATH="$TMP/shim-bin:$PATH" run_hook "$S1" "$R")"
echo junk > "$R/.git/index"
check "a failing git status is not a clean tree" block "$(run_hook '{}' "$R")"
echo

echo "Test 15: Pass cache notices names, modes, override files and requirements.txt"
R="$TMP/cache"; new_repo "$R"
reruns() {
  # $1 = description. Passes when the hook runs the tests again.
  local before after
  before=$(wc -l < "$TMP/count"); run_hook '{}' "$R" >/dev/null; after=$(wc -l < "$TMP/count")
  if [[ "$after" -gt "$before" ]]; then echo "  ✓ re-runs after $1"; else echo "  ✗ stale cache after $1"; FAILED=$((FAILED+1)); fi
}
: > "$TMP/count"; echo "echo run >> $TMP/count" > "$R/.claude/test-command"
echo 'x = 1' > "$R/new.py"; reruns "a new file"
mv "$R/new.py" "$R/renamed.py"; reruns "renaming an untracked file"
chmod +x "$R/renamed.py"; reruns "a mode change on an untracked file"
echo "# note" >> "$R/.claude/test-command"; reruns "editing test-command"
echo "tests/a.py::t" > "$R/.claude/known-test-failures"; reruns "editing known-test-failures"
mkfifo "$R/aaa-pipe" 2>/dev/null || true; ln -s nowhere "$R/aab"; reruns "adding an unreadable entry"
echo 'x = 2' > "$R/renamed.py"; reruns "editing a file listed after it"
echo 'dep==1' > "$R/requirements.txt"; reruns "adding requirements.txt"
N=$(wc -l < "$TMP/count"); run_hook '{}' "$R" >/dev/null
[[ "$(wc -l < "$TMP/count")" == "$N" ]] && echo "  ✓ unchanged tree uses the cache" || { echo "  ✗ cache never hits"; FAILED=$((FAILED+1)); }
R="$TMP/unborn"; mkdir -p "$R/.claude"; git -C "$R" init -q; : > "$R/pyproject.toml"
echo "echo run >> $TMP/count" > "$R/.claude/test-command"; echo 'x = 1' > "$R/a.py"; git -C "$R" add .
reruns "the first run before any commit"; echo 'x = 2' > "$R/a.py"; reruns "editing a staged file before any commit"
R="$TMP/nested"; new_repo "$R"; echo "echo run >> $TMP/count" > "$R/.claude/test-command"
new_repo "$TMP/sub-origin"; git -C "$R" -c protocol.file.allow=always submodule add -q "$TMP/sub-origin" sub 2>/dev/null; commit_all "$R"
new_repo "$R/inner"; echo 1 > "$R/sub/a.py"; echo 1 > "$R/inner/a.py"; reruns "dirtying a submodule and a nested repo"
echo 2 > "$R/sub/a.py"; reruns "a second edit in a dirty submodule"
echo 2 > "$R/inner/a.py"; reruns "a second edit in a nested repo"
N=$(wc -l < "$TMP/count"); run_hook '{}' "$R" >/dev/null
[[ "$(wc -l < "$TMP/count")" == "$N" ]] && echo "  ✓ unchanged nested repos use the cache" || { echo "  ✗ cache never hits with nested repos"; FAILED=$((FAILED+1)); }
R="$TMP/planted"; new_repo "$R"; echo keep > "$TMP/victim"; echo 3 > "$R/a.py"
# exec keeps the PID, so the link sits exactly where a <file>.tmp.<PID> name would go.
echo '{}' | CLAUDE_PROJECT_DIR="$R" bash -c 'ln -s "$2" "$CLAUDE_PROJECT_DIR/.claude/.verify-completion-pass.tmp.$$"; exec bash "$1"' _ "$HOOK" "$TMP/victim" >/dev/null 2>&1 || true
[[ "$(cat "$TMP/victim")" == keep ]] && echo "  ✓ a planted temp-file link is not followed" || { echo "  ✗ wrote through a planted link"; FAILED=$((FAILED+1)); }
R="$TMP/txt"; new_repo "$R"; echo 'touch ran-marker; false' > "$R/.claude/test-command"
echo 'dep==1' > "$R/requirements.txt"
check "requirements.txt alone triggers a test run" block "$(run_hook '{}' "$R")"
rm -f "$R/requirements.txt" "$R/ran-marker"; mkdir "$R/docs"; echo hi > "$R/docs/notes.txt"
check "docs/*.txt does not" silent "$(run_hook '{}' "$R")"
echo

echo "Test 16: pytest exit 5 passes only when the project never had tests"
FAKE="$TMP/bin"; mkdir "$FAKE"
fake_pytest() { printf '#!/bin/sh\ncat <<"OUT"\n%s\nOUT\nexit %s\n' "$2" "$1" > "$FAKE/pytest"; chmod +x "$FAKE/pytest"; }
# The fake pytest is outside the repo, so changing it would not miss the pass cache.
pytest_hook() { rm -f "$2/.claude/.verify-completion-pass"; echo "$1" | PATH="$FAKE:$PATH" CLAUDE_PROJECT_DIR="$2" bash "$HOOK" 2>/dev/null || true; }
pytest_repo() { new_repo "$1"; rm "$1/.claude/test-command"; mkdir "$1/tests"; : > "$1/tests/__init__.py"; commit_all "$1"; }
fake_pytest 5 "no tests ran in 0.01s"
R="$TMP/five"; pytest_repo "$R"; echo 'x = 1' > "$R/a.py"
check "no tests in HEAD: allowed" silent "$(pytest_hook '{}' "$R")"
echo pytest > "$R/.claude/test-command"
check "custom command: exit 5 blocks" block "$(pytest_hook '{}' "$R")"
rm "$R/.claude/test-command"; echo 'def test_a(): pass' > "$R/tests/test_a.py"; commit_all "$R"
start_session "$R" 2>/dev/null || true
echo 'x = 2' > "$R/a.py"; git -C "$R" rm -qf tests/test_a.py; mkdir -p "$R/tests"
check "deleting all tests blocks" block "$(pytest_hook "$S1" "$R")"
commit_all "$R"; mkdir -p "$R/tests"
check "deleting all tests and committing blocks" block "$(pytest_hook "$S1" "$R")"
for code in 1 2 3 4; do
  R="$TMP/code$code"; pytest_repo "$R"; echo 'x = 1' > "$R/a.py"; fake_pytest "$code" "boom"
  check "exit $code blocks" block "$(pytest_hook '{}' "$R")"
done
echo

echo "Test 17: Known-failures mode"
R="$TMP/known"; pytest_repo "$R"; echo 'x = 1' > "$R/a.py"
printf '%s\n' 'tests/t.py::known' 'tests/t.py::known_err' > "$R/.claude/known-test-failures"
K='FAILED tests/t.py::known - ImportError: no module named x'
fake_pytest 1 "$K"; check "known failure mentioning ImportError passes" silent "$(pytest_hook '{}' "$R")"
fake_pytest 1 "$K
ERROR tests/t.py::known_err - RuntimeError"; check "known ERROR id passes" silent "$(pytest_hook '{}' "$R")"
fake_pytest 1 "$K
ERROR tests/t.py::fresh - RuntimeError"; check "new ERROR id blocks" block "$(pytest_hook '{}' "$R")" "tests/t.py::fresh"
fake_pytest 1 "$K
FAILED tests/t.py::fresh - assert 0"; check "new FAILED id blocks" block "$(pytest_hook '{}' "$R")" "tests/t.py::fresh"
echo 'tests/bad.py' >> "$R/.claude/known-test-failures"
fake_pytest 2 "ERROR tests/bad.py - ModuleNotFoundError
!!!!!!!! Interrupted: 1 error during collection !!!!!!!!"
check "collection error blocks even when listed as known" block "$(pytest_hook '{}' "$R")" "tests/bad.py"
fake_pytest 4 "$K
ImportError while loading conftest '/x/conftest.py'."
check "conftest import error blocks" block "$(pytest_hook '{}' "$R")" "conftest"
echo

echo "Test 17b: Known-failures mode needs a normal test run and whole ids"
for code in 2 3 4 137; do
  fake_pytest "$code" "$K"; check "exit $code with only known failures blocks" block "$(pytest_hook '{}' "$R")" "exit $code"
done
fake_pytest 1 "$K
!!!!!!!!!!!!!!!!!!!! stopping after 1 failures !!!!!!!!!!!!!!!!!!!!"
check "a run that stopped early blocks" block "$(pytest_hook '{}' "$R")"
echo 'make test' > "$R/.claude/test-command"; printf '#!/bin/sh\npytest || exit 2\n' > "$FAKE/make"; chmod +x "$FAKE/make"
fake_pytest 1 "$K"; check "make's exit 2 for a known failure passes" silent "$(pytest_hook '{}' "$R")"
fake_pytest 1 "$K
FAILED tests/t.py::fresh"; check "make's exit 2 for a new failure blocks" block "$(pytest_hook '{}' "$R")" "tests/t.py::fresh"
rm "$R/.claude/test-command"
echo 'tests/t.py::p[a - b]' > "$R/.claude/known-test-failures"
fake_pytest 1 "FAILED tests/t.py::p[a - b] - assert 0"; check "known parameter id containing ' - ' passes" silent "$(pytest_hook '{}' "$R")"
fake_pytest 1 "FAILED tests/t.py::p[a - c] - assert 0"; check "another parameter blocks, with its whole id" block "$(pytest_hook '{}' "$R")" "tests/t.py::p[a - c] "
echo 'tests/t.py::p[a' > "$R/.claude/known-test-failures"
check "an id cut off in its brackets matches nothing" block "$(pytest_hook '{}' "$R")"
: > "$R/.claude/known-test-failures"
check "an empty list excuses nothing" block "$(pytest_hook '{}' "$R")"
echo

echo "Test 18: .claude/test-command works for any project type"
R="$TMP/rust"; new_repo "$R"; rm "$R/pyproject.toml"; : > "$R/Cargo.toml"; commit_all "$R"; touch "$R/broken"
check "failing command in a Rust project blocks" block "$(run_hook '{}' "$R")"
rm "$R/broken"; echo x > "$R/a.rs"; echo 'f() { [ $# -eq 0 ]; }; f' > "$R/.claude/test-command"
check "no pytest flags are appended" silent "$(run_hook '{}' "$R")"
R="$TMP/node"; new_repo "$R"; rm "$R/pyproject.toml"; commit_all "$R"
echo '{"scripts":{"test":"exit 1"}}' > "$R/package.json"
check "replaces npm test in a Node project" silent "$(run_hook '{}' "$R")"
touch "$R/broken"; check "and blocks when it fails" block "$(run_hook '{}' "$R")"
rm "$R/broken"; : > "$R/pyproject.toml"
check "mixed Python/Node project still runs npm test" block "$(run_hook '{}' "$R")"
rm "$R/pyproject.toml" "$R/.claude/test-command"
check "without a test-command npm test runs" block "$(run_hook '{}' "$R")"
echo

echo "Test 19: npm placeholder, tsc and mypy"
R="$TMP/types"; new_repo "$R"; rm "$R/pyproject.toml" "$R/.claude/test-command"
echo '{"scripts":{"test":"echo \"Error: no test specified\" && exit 1"}}' > "$R/package.json"
check "npm init's placeholder is not a failing test" silent "$(run_hook '{}' "$R")"
echo '{}' > "$R/tsconfig.json"; echo node_modules > "$R/.gitignore"
check "no local tsc: no type check" silent "$(run_hook '{}' "$R")"
mkdir -p "$R/node_modules/.bin"; printf '#!/bin/sh\necho "a.ts(1,1): error TS1"\nexit 2\n' > "$R/node_modules/.bin/tsc"; chmod +x "$R/node_modules/.bin/tsc"
echo 1 > "$R/a.ts"
check "type errors from the local tsc block" block "$(run_hook '{}' "$R")" "TS1"
rm "$R/package.json" "$R/tsconfig.json"; : > "$R/pyproject.toml"
printf '#!/bin/sh\necho "a.py:1: error: bad"\nexit 1\n' > "$FAKE/mypy"; chmod +x "$FAKE/mypy"
check "mypy without mypy.ini doesn't run" silent "$(pytest_hook '{}' "$R")"
: > "$R/mypy.ini"
check "mypy errors block" block "$(pytest_hook '{}' "$R")" "a.py:1"
echo

echo "Test 20: Checks that run out of time end with a notice, not in silence"
R="$TMP/slow"; new_repo "$R"; touch "$R/a.py"
# One test process ignores TERM, as a hung one may.
cat > "$TMP/slow-tests" <<EOF
sh -c 'trap "" TERM; echo \$\$ >> $TMP/pids; exec sleep 60' &
sh -c 'echo \$\$ >> $TMP/pids; exec sleep 60'
EOF
echo "bash $TMP/slow-tests" > "$R/.claude/test-command"
none_left() {
  # $1 = description. Passes when both test processes started and are gone.
  local pid left=""
  for pid in $(cat "$TMP/pids" 2>/dev/null); do
    if kill -0 "$pid" 2>/dev/null; then left="$left $pid"; kill -KILL "$pid"; fi
  done
  if [[ -z "$left" && "$(wc -l < "$TMP/pids" | tr -d ' ')" == 2 ]]; then echo "  ✓ $1"
  else echo "  ✗ $1 (left:$left)"; FAILED=$((FAILED+1)); fi
}
sed 's/^time_limit=.*/time_limit=2/' "$HOOK" > "$TMP/short-hook.sh"
OUT=$(HOOK="$TMP/short-hook.sh"; run_hook '{}' "$R")
check "a notice that doesn't block" notice "$OUT"
if [[ "$(jq -r '.systemMessage' <<<"$OUT")" == "Not verified:"*"This is not a pass."* ]]; then echo "  ✓ it says the work is not verified"; else echo "  ✗ wrong notice: $OUT"; FAILED=$((FAILED+1)); fi
if [[ ! -e "$R/.claude/.verify-completion-pass" ]]; then echo "  ✓ not remembered as a pass"; else echo "  ✗ a cut-off run was cached as a pass"; FAILED=$((FAILED+1)); fi
none_left "no test process is left after the notice"
: > "$TMP/pids"
echo '{}' | CLAUDE_PROJECT_DIR="$R" bash "$HOOK" >/dev/null 2>&1 & HOOK_PID=$!
for _ in {1..100}; do if [[ "$(wc -l < "$TMP/pids")" -ge 2 ]]; then break; fi; sleep 0.1; done
kill -TERM "$HOOK_PID"; wait "$HOOK_PID" 2>/dev/null || true; sleep 0.2
none_left "nor when the hook itself is stopped"
LIMIT=$(sed -n 's/^time_limit=//p' "$HOOK"); TIMEOUT=$(jq '.hooks.Stop[0].hooks[0].timeout' "$SCRIPT_DIR/../hooks.json")
if [[ "$LIMIT" -gt 0 && $((LIMIT + 10)) -le "$TIMEOUT" ]]; then echo "  ✓ the limit ($LIMIT s) leaves time before the hook timeout ($TIMEOUT s)"; else echo "  ✗ limit $LIMIT s is too close to the hook timeout $TIMEOUT s"; FAILED=$((FAILED+1)); fi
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
