#!/bin/bash
set -uo pipefail
# Note: -e removed to allow proper error handling
#
# Stop hook: run the project's tests/type checks before Claude finishes.
#
# It fires on every Stop, including Q&A turns, so it does nothing when:
#   1. a workflow, subagent or teammate is still running (it may be mid-edit;
#      Stop fires again when that work wakes Claude up), or
#   2. a git root has no uncommitted source changes and no new commits since
#      the session started, or
#   3. the same change fingerprint already passed.
# Roots checked: the project directory, plus the worktree Claude entered.
# Output contract: {"decision":"block",...} on failure, a {"systemMessage":...}
# notice when the bypass file exists or the checks didn't finish, else silent.
# Tool output goes to stderr so stdout stays a single JSON object.

input=$(cat)

command -v jq &>/dev/null || exit 0

# Stop-hook retry guard (prevents infinite loops)
stop_hook_active=$(echo "$input" | jq -r '.stop_hook_active // "false"' 2>/dev/null || echo "false")
[ "$stop_hook_active" = "true" ] && exit 0

# Shells and monitors don't count: a dev server may run all session, and
# waiting for it would turn verification off.
# Compare the printed value: jq 1.6 -e also exits 0 when the input is empty.
busy=$(echo "$input" | jq -r 'any(.background_tasks[]?; .status == "running" and (.type | IN("workflow", "subagent", "teammate")))' 2>/dev/null)
[ "$busy" = "true" ] && exit 0

project_dir="${CLAUDE_PROJECT_DIR:-$(pwd)}"
where=""  # names the worktree in block reasons; empty for the project directory

block() {
  # $1 = reason (shown to Claude), $2 = systemMessage (shown to user)
  jq -cn --arg reason "$where$1" --arg msg "$2" '{decision: "block", reason: $reason, systemMessage: $msg}'
  exit 0
}

# Bypass file - allows skipping verification for known issues
# Create .claude/skip-test-verification to bypass test checks
bypass_file="$project_dir/.claude/skip-test-verification"
if [ -f "$bypass_file" ]; then
  reason=$(head -n 1 "$bypass_file" 2>/dev/null || echo "Bypass file present")
  jq -cn --arg msg "Test verification bypassed: $reason" '{systemMessage: $msg}'
  exit 0
fi

cd "$project_dir" 2>/dev/null || block "verify-completion: cannot cd into project dir: $project_dir" "Verification failed: project directory inaccessible"

# Override files always come from the project directory, also when a worktree
# is checked: they are usually untracked, so a worktree has no copy.
# Known failures: one test id per line (e.g., tests/test_foo.py::TestClass::test_method)
known_failures_file="$project_dir/.claude/known-test-failures"
# Custom test command: first non-comment line of .claude/test-command.
# An empty or comment-only file falls through to the defaults.
custom_test_cmd_file="$project_dir/.claude/test-command"
custom_cmd=""
if [ -f "$custom_test_cmd_file" ]; then
  custom_cmd=$(grep -v '^[[:space:]]*#' "$custom_test_cmd_file" 2>/dev/null | grep -v '^[[:space:]]*$' | head -1 || true)
fi
# One "<fingerprint> <root>" line per verified root.
cache_file="$project_dir/.claude/.verify-completion-pass"

# Docs and agent state never need a test run. *.txt does: requirements.txt and
# CMakeLists.txt change what the tests do.
pathspec=(-- . ':(exclude)*.md' ':(exclude)*.rst' ':(exclude)docs/**' ':(exclude).claude/**')

common_dir_of() { (cd "$1" 2>/dev/null && cd "$(git rev-parse --git-common-dir 2>/dev/null || echo /nonexistent)" 2>/dev/null && pwd -P); }

# Written by scripts/record-session-baseline.sh at SessionStart, which explains
# the name and format.
session_id=$(echo "$input" | jq -r '.session_id // ""' 2>/dev/null | tr -cd 'A-Za-z0-9_-')
project_common=$(common_dir_of "$project_dir")
baseline_file="${CLAUDE_PLUGIN_DATA:-}/session-baselines/$session_id-$(printf '%s' "$project_dir" | git hash-object --stdin 2>/dev/null)"
if [ -z "${CLAUDE_PLUGIN_DATA:-}" ] || [ -z "$session_id" ] || [ ! -f "$baseline_file" ]; then
  baseline_file=""
fi

# ---------------------------------------------------------------------------
# Change detection (all of these run inside the root being checked)
# ---------------------------------------------------------------------------

# True when HEAD has source commits that did not exist at session start, on a
# local or remote-tracking branch. Pushing a commit doesn't make it old, so
# commit-and-push in one turn is still verified; commits pulled during the
# session are verified too. Without a baseline, old and new commits look the
# same, so only uncommitted changes count then.
has_new_commits() {
  [ -n "$baseline_file" ] || return 1
  git rev-parse --verify -q HEAD >/dev/null 2>&1 || return 1
  local found
  # --ignore-missing: a recorded branch tip may have been garbage-collected.
  if ! found=$({ echo HEAD; grep -E '^[0-9a-f]+$' "$baseline_file" | sed 's/^/^/'; } \
    | git rev-list --ignore-missing --max-count=1 --stdin "${pathspec[@]}" 2>/dev/null); then
    return 0  # can't tell, so verify
  fi
  [ -n "$found" ]
}

# Print the state of the working tree: commit, tracked edits, and untracked
# names, modes and contents. Submodules and nested repos are entered, because
# the outer repo reports them only as "dirty", whatever was edited.
# Returns 1 when git can't tell.
tree_state() {
  local base
  # Before the first commit, compare with the empty tree.
  base=$(git rev-parse --verify -q HEAD 2>/dev/null) || base=$(git hash-object -t tree /dev/null) || return 1
  echo "$base"
  git diff --no-ext-diff --no-textconv --full-index "$base" "${pathspec[@]}" 2>/dev/null || return 1
  git ls-files -z --others --exclude-standard "${pathspec[@]}" 2>/dev/null | while IFS= read -r -d '' f; do
    mode=-
    [ -x "$f" ] && mode=x
    if [ -L "$f" ]; then mode="link $(readlink "$f")"; fi
    printf '%s\0%s\0' "$mode" "$f"
  done
  # hash-object stops at the first path it can't read, so pass regular files only.
  git ls-files -z --others --exclude-standard "${pathspec[@]}" 2>/dev/null | while IFS= read -r -d '' f; do
    if [ -f "$f" ] && [ -r "$f" ]; then printf './%s\0' "$f"; fi
  done | xargs -0 git hash-object --no-filters -- 2>/dev/null
  # Nested repos are listed with a trailing slash, submodules have mode 160000.
  {
    git ls-files -z --others --exclude-standard "${pathspec[@]}" 2>/dev/null
    git ls-files -z --stage "${pathspec[@]}" 2>/dev/null | while IFS= read -r -d '' f; do
      case "$f" in 160000*) printf '%s/\0' "${f#*$'\t'}" ;; esac
    done
  } | while IFS= read -r -d '' f; do
    case "$f" in */) ;; *) continue ;; esac
    [ -e "$f.git" ] || continue
    printf 'repo %s\0' "$f"
    (cd "$f" && tree_state) || exit 1
  done
}

# Everything that decides the result: the tree and the override files.
fingerprint_root() {
  {
    tree_state || return 1
    for f in "$custom_test_cmd_file" "$known_failures_file"; do
      echo "override $(git hash-object --no-filters -- "$f" 2>/dev/null)"
    done
  } | git hash-object --stdin 2>/dev/null
}

remember_pass() {
  # $1 = fingerprint, $2 = root. Replaces that root's line only.
  mkdir -p "$(dirname "$cache_file")" 2>/dev/null || return 0
  # mktemp, because a predictable name could be a planted symlink.
  local tmp
  tmp=$(mktemp "$cache_file.XXXXXX" 2>/dev/null) || return 0
  {
    [ -f "$cache_file" ] && awk -v root="$2" 'NF > 1 && substr($0, index($0, " ") + 1) != root' "$cache_file" 2>/dev/null
    printf '%s %s\n' "$1" "$2"
  } > "$tmp" 2>/dev/null
  mv -f "$tmp" "$cache_file" 2>/dev/null || rm -f "$tmp"
}

# ---------------------------------------------------------------------------
# Test runs
# ---------------------------------------------------------------------------
tail_of() { printf '%s' "$1" | tail -n 15; }

# True when pytest's "no tests collected" (exit 5) is the normal state of this
# project. The session-start commit is checked too, so deleting every test and
# committing that still blocks.
never_had_tests() {
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
  local ref refs=HEAD
  if [ -n "$baseline_file" ]; then refs="HEAD $(head -n 1 "$baseline_file" | grep -E '^[0-9a-f]+$')"; fi
  for ref in $refs; do
    git rev-parse --verify -q "$ref^{commit}" >/dev/null 2>&1 || continue
    if git ls-tree -r --name-only "$ref" 2>/dev/null \
      | grep -vE '(^|/)(__init__|conftest)\.py$' \
      | grep -E '(^|/)(test_[^/]*|[^/]*_test)\.py$|(^|/)tests?/(.*/)?[^/]*\.py$' >/dev/null; then
      return 1
    fi
  done
  return 0
}

run_tests() {
  # $1 = command, $2 = "default" or "custom"
  # TRUST BOUNDARY: the command from .claude/test-command is executed verbatim
  # with this hook's privileges. Anyone who can write .claude/ can run
  # arbitrary commands when the Stop hook fires. This is intentional (the file
  # is a local developer override) — do not feed it untrusted content.
  #
  # pytest options go through PYTEST_ADDOPTS rather than onto the command, so
  # `make test` or `npm run test:unit` don't receive flags they don't know.
  local out code opts="--tb=short -rfE"
  # With known failures, stopping at the first one would leave the rest unrun.
  [ -f "$known_failures_file" ] && opts="--tb=no -rfE --maxfail=0"
  out=$(PYTEST_ADDOPTS="${PYTEST_ADDOPTS:-} $opts" bash -c "$1" 2>&1 </dev/null)
  code=$?

  if [ "$code" -eq 5 ] && [ "$2" = default ] && never_had_tests; then
    return 0
  fi

  if [ ! -f "$known_failures_file" ]; then
    if [ "$code" -ne 0 ]; then
      echo "$out" >&2
      block "Tests failed. Please fix failing tests. Last output:
$(tail_of "$out")" "Verification failed: tests not passing"
    fi
    return 0
  fi

  # When collection breaks, the remaining tests never ran, so a list of known
  # failures can't excuse it. Anchored, because a known failure's own summary
  # line ("FAILED x - ImportError: ...") is not a collection error.
  local fatal='^(ImportError|ModuleNotFoundError|SyntaxError)|^_+ ERROR collecting |errors? during collection'
  if grep -qE "$fatal" <<<"$out"; then
    block "Test collection failed: $(grep -E "^ERROR |$fatal" <<<"$out" | head -3)" "Verification failed: test import/collection error"
  fi

  # pytest prints a "!!!! ... !!!!" banner when it stops early, and exits with
  # 1 only for ordinary failures. `make` turns that 1 into 2. Any other code
  # means a crash or a usage error, so the listed failures are not the whole
  # result.
  if grep -qE '^!{3,} .* !{3,}$' <<<"$out" || { [ "$code" -gt 1 ] && ! { [ "$code" -eq 2 ] && [ "$2" = custom ]; }; }; then
    block "The test run did not finish normally (exit $code), so known failures can't be told from the rest. Last output:
$(tail_of "$out")" "Verification failed: test run incomplete"
  fi

  # ERROR lines are setup/teardown errors; they count like failures.
  # A line is "<id> - <message>", and a parametrized id may contain " - " too.
  # So look for the known id at the start of the line, and ignore known ids cut
  # off inside their brackets: they would match every parameter set.
  local actual new
  actual=$(grep -E '^(FAILED|ERROR) [^ ]' <<<"$out" | sed -E 's/^(FAILED|ERROR) //' | LC_ALL=C sort -u)
  if [ -z "$actual" ] && [ "$code" -ne 0 ]; then
    block "Tests failed with unknown error:
$(tail_of "$out")" "Verification failed: test command returned non-zero exit code"
  fi
  new=$(echo "$actual" | KNOWN="$known_failures_file" awk '
    BEGIN {
      while ((getline id < ENVIRON["KNOWN"]) > 0)
        if (id != "" && id !~ /^#/ && (id !~ /\[/ || id ~ /\]$/)) known[id] = 1
    }
    $0 == "" { next }
    {
      for (id in known) if ($0 == id || index($0, id " - ") == 1) next
      dash = index($0, " - "); bracket = index($0, "[")
      if (bracket && bracket < dash) { close_at = index($0, "] - "); dash = close_at ? close_at + 1 : 0 }
      print (dash ? substr($0, 1, dash - 1) : $0)
    }' | tr '\n' ' ')
  if [ -n "$new" ]; then
    block "New test failures detected: $new" "Verification failed: new test failures"
  fi
}

verify_root() {
  local root="$1" fingerprint="" out is_python=false
  cd "$root" 2>/dev/null || block "verify-completion: cannot cd into $root" "Verification failed: directory inaccessible"

  # Non-git directories have no change detection, so they always verify.
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    # A failed status (corrupt index, say) is not "no changes".
    local changes
    if changes=$(git status --porcelain --untracked-files=normal "${pathspec[@]}" 2>/dev/null) \
      && [ -z "$changes" ] && ! has_new_commits; then
      return 0
    fi
    # No fingerprint means no caching, so verify every time.
    fingerprint=$(fingerprint_root) || fingerprint=""
    if [ -n "$fingerprint" ] && grep -qxF -- "$fingerprint $root" "$cache_file" 2>/dev/null; then
      return 0
    fi
  fi

  if [ -f pyproject.toml ] || [ -f setup.py ]; then is_python=true; fi

  # The custom command replaces the default test command. In a mixed
  # Python/Node project it replaces pytest only, so `npm test` still runs.
  if [ -n "$custom_cmd" ]; then
    run_tests "$custom_cmd" custom
  elif [ "$is_python" = true ]; then
    if command -v uv &> /dev/null && [ -f uv.lock ]; then
      run_tests "uv run pytest" default
    elif command -v pytest &> /dev/null && [ -d tests ]; then
      run_tests "pytest" default
    fi
  fi

  if [ -f package.json ]; then
    if [ -z "$custom_cmd" ] || [ "$is_python" = true ]; then
      local has_test
      has_test=$(jq -r '.scripts.test // ""' package.json 2>/dev/null || echo "")
      # npm init's placeholder always fails — treat it as "no tests".
      if [ -n "$has_test" ] && [[ "$has_test" != *"no test specified"* ]]; then
        if ! out=$(npm test 2>&1 </dev/null); then
          echo "$out" >&2
          block "Tests failed. Please fix failing tests before completing. Last output:
$(tail_of "$out")" "Verification failed: tests not passing"
        fi
      fi
    fi

    # Only type-check with a project-local tsc: `npx --no-install` would fail
    # (and block the stop) when TypeScript isn't installed in node_modules.
    if [ -f tsconfig.json ] && [ -x node_modules/.bin/tsc ]; then
      if ! out=$(npx --no-install tsc --noEmit 2>&1); then
        echo "$out" >&2
        block "TypeScript compilation errors. Please fix type errors:
$(tail_of "$out")" "Verification failed: type errors found"
      fi
    fi
  fi

  if [ "$is_python" = true ] && [ -f mypy.ini ] && command -v mypy &> /dev/null; then
    if ! out=$(mypy . 2>&1); then
      echo "$out" >&2
      block "Type check errors. Please fix type errors:
$(tail_of "$out")" "Verification failed: mypy errors found"
    fi
  fi

  # All checks passed — remember this fingerprint so the next Stop is free.
  if [ -n "$fingerprint" ]; then remember_pass "$fingerprint" "$root"; fi
  return 0
}

# CLAUDE_PROJECT_DIR stays at the main checkout when Claude enters a worktree;
# only the payload's cwd follows. Print the matching directory there, or
# nothing when cwd is in the same checkout or in an unrelated repo.
entered_worktree() {
  local cwd top prefix
  cwd=$(echo "$input" | jq -r '.cwd // ""' 2>/dev/null)
  [ -n "$cwd" ] && [ -n "$project_common" ] || return 0
  [ "$(common_dir_of "$cwd")" = "$project_common" ] || return 0
  top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null)
  if [ -z "$top" ] || [ "$top" = "$(git -C "$project_dir" rev-parse --show-toplevel 2>/dev/null)" ]; then
    return 0
  fi
  # A session opened in a monorepo package checks the same package there.
  prefix=$(git -C "$project_dir" rev-parse --show-prefix 2>/dev/null)
  prefix="${prefix%/}"
  if [ -n "$prefix" ] && [ -d "$top/$prefix" ]; then top="$top/$prefix"; fi
  printf '%s' "$top"
}

# Check both: the worktree is where the work is, and the project directory may
# still hold failing changes from before the switch.
check_roots() {
  local worktree
  worktree=$(entered_worktree)
  verify_root "$project_dir"
  if [ -n "$worktree" ]; then
    where="In worktree $worktree: "
    verify_root "$worktree"
  fi
  exit 0
}

# Claude Code drops the output of a hook that reaches the timeout in hooks.json
# (300 s), so stop earlier and say so. macOS has no `timeout` command.
time_limit=285
set -m  # a process group per job, so that one kill reaches every test process
(check_roots) & checks=$!
(sleep "$time_limit"; kill -TERM -- "-$checks") >/dev/null 2>&1 & timer=$!
set +m
trap 'kill -KILL -- "-$checks" "-$timer" 2>/dev/null; exit 1' TERM INT HUP
wait "$checks"; code=$?
kill -KILL -- "-$timer" 2>/dev/null
# check_roots always exits with 0, so anything else means it was cut off.
[ "$code" -eq 0 ] && exit 0
sleep 2  # let the tests clean up after TERM
kill -KILL -- "-$checks" 2>/dev/null
jq -cn --arg msg "Not verified: the tests and type checks were stopped before they finished (limit: $time_limit seconds). This is not a pass. Run them yourself, or put a faster command in .claude/test-command." '{systemMessage: $msg}'
exit 0
