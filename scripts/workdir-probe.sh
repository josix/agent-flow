#!/bin/bash
# workdir-probe.sh — identify the directory a run works in and write the one
# diff that every reviewer (Lawliet, Panelist, Codex) reads.
#
# Usage:
#   bash workdir-probe.sh --workdir <abs> [--base <tree>] [--fix-base <tree>]
#                         [--withheld-base <withheld_id>] [--out <dir>]
#   bash workdir-probe.sh --workdir <abs> --reviewed <files_path>
#
# The first form snapshots the working tree (tracked + untracked, not ignored)
# as a git tree through a temporary index and diffs tree to tree. It adds objects
# to the repository, but never touches the files, the index or the config. Don't
# run `git diff <tree>` yourself: against the working tree it shows every
# untracked file as deleted.
#   --base           what the change is measured from; default: the merge base with
#                    the remote default branch, else HEAD
#   --fix-base       also write the diff since this tree (the last fix round), from
#                    the same snapshot
#   --withheld-base  withheld_id of an earlier probe: count only what changed since
#   --out            default <workdir>/.claude/agent-flow-diff
# Prints one JSON object:
#   root, root_id (dev:inode), git, tree, base,
#   changed_count, files_path (all names),
#   reviewed_id (hash of the contents of those files),
#   diff_path, scope_id and end_id (the first and the last line of the diff file),
#   fix_diff_path, fix_scope_id, fix_end_id, fix_changed_count,
#   unreadable (first 50 changed files whose content the diff can't show),
#   withheld_secrets, withheld_id, notes, configured{tests,types,lint,build}
#
# The second form re-hashes the files listed in files_path and prints
# {root, root_id, git, tree, reviewed_id, changed_reviewed, withheld_id}; changed_reviewed names
# up to 10 of those files that differ from the probe that listed them. Run it before and after a
# check: an equal reviewed_id means the check ran on the code that was reviewed,
# even when it left new artifacts behind.
#
# Trees and diffs leave out files with secret-like names (any case, tracked or
# not), .claude/, .agentic-retrieval/ and graphify-out/. The names of secrets are
# not reported, so nobody is pointed at them. Whatever else the diff can't show,
# such as edits inside a submodule, is counted in notes. Only agent-flow's own
# output and files that git ignores go unmentioned.
#
# In the diff, each line of a hunk starts with its line number in the new file.
#
# Size limits for the diff text: added files over AGENT_FLOW_CODEX_MAX_FILE_BYTES
# (100000) or under artifact paths are listed by name only; past
# AGENT_FLOW_CODEX_MAX_DIFF_CHARS (800000), counted with the line numbers, the
# diff is replaced by --stat.
#
# Outside git: root, root_id and configured only. Any error: exit 1, message on stderr.

set -euo pipefail
export LC_ALL=C
# A caller's git environment could point at another repository or change the diff.
# GIT_CONFIG_* stays: containers use it to mark a directory as safe.
for v in ${!GIT_@}; do
  case "$v" in GIT_CONFIG*|GIT_EXEC_PATH) ;; *) unset "$v" ;; esac
done
export GIT_NO_REPLACE_OBJECTS=1

# Settings that would block the snapshot, hide edits from it, run a hook, or write
# next to the real index. (Not `command git`: in bash 3.2, set -e then ignores a surrounding `if`.)
GIT=$(type -P git) || { echo "error: git not found" >&2; exit 1; }
git() {
  "$GIT" --no-optional-locks -c core.safecrlf=false -c core.fsmonitor=false -c core.ignoreStat=false \
    -c core.splitIndex=false -c core.hooksPath=/dev/null -c core.quotePath=true -c diff.suppressBlankEmpty=false "$@"
}

die() { echo "error: $1" >&2; exit 1; }

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
WORKDIR=""; BASE=""; FIX_BASE=""; WITHHELD_BASE=""; OUT=""; REVIEWED=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --workdir|--base|--fix-base|--withheld-base|--out|--reviewed)
      [[ $# -ge 2 && -n "$2" ]] || die "$1 requires a value" ;;
    *) die "unknown argument: $1" ;;
  esac
  case "$1" in
    --workdir) WORKDIR="$2" ;;
    --base) BASE="$2" ;;
    --fix-base) FIX_BASE="$2" ;;
    --withheld-base) WITHHELD_BASE="$2" ;;
    --out) OUT="$2" ;;
    --reviewed) REVIEWED="$2" ;;
  esac
  shift 2
done
[[ -n "$WORKDIR" ]] || die "--workdir is required"
[[ "$WORKDIR" == /* ]] || die "--workdir must be an absolute path: $WORKDIR"
[[ -d "$WORKDIR" ]] || die "--workdir is not a directory: $WORKDIR"
[[ -z "$OUT" || "$OUT" == /* ]] || die "--out must be an absolute path: $OUT"
[[ -z "$REVIEWED" || -f "$REVIEWED" ]] || die "--reviewed file not found: $REVIEWED"

cd "$WORKDIR" || die "cannot enter $WORKDIR"
ROOT=$(pwd -P)
ROOT_ID=$(stat -c '%d:%i' . 2>/dev/null || stat -f '%d:%i' .)  # GNU, then BSD
OWN_OUT=false
if [[ -z "$OUT" ]]; then
  OWN_OUT=true
  OUT="$ROOT/.claude/agent-flow-diff"
  # A repository can ship .claude as a link that sends the diff outside the project.
  if [[ -L "$ROOT/.claude" || -L "$OUT" ]]; then die "$OUT goes through a symlink; not writing there"; fi
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

json_str() {
  local s="$1"
  s="${s//\\/\\\\}"; s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"; s="${s//$'\t'/\\t}"; s="${s//$'\r'/\\r}"
  printf '"%s"' "$(printf '%s' "$s" | tr -d '\000-\037')"
}

# Which files are left out, as git pathspecs, so that git does the matching in any case
# (.ENV, Deploy.PEM). The names are at least as strict as hooks/scripts/validate-changes.sh,
# without its exceptions for example and source files: what passes here can reach an
# external reviewer.
SECRET_NAMES=(
  .env '.env[._-]*' '*.env' .envrc '*.pem' '*.pem.*' '*.key' '*.key.bak' '*.p8' '*.p12' '*.pfx' '*.ppk' '*.jks' '*.keystore'
  'id_rsa*' 'id_dsa*' 'id_ecdsa*' 'id_ed25519*' authorized_keys
  credentials 'credentials.*' 'credentials-*.json' '*.credentials' .git-credentials
  secret secrets 'secrets.*' '*.secret' '*.secrets' 'secret*.yaml' 'secret*.yml' 'secret*.json'
  '*[-_]secrets.yaml' '*[-_]secrets.yml' '*[-_]secrets.json' 'service-account*.json' 'service_account*.json'
  '*.env.local' '*.env.prod*' '*.env.dev*' '*.env.stag*' '*.env.test' env.local env.production env.staging local.settings.json
  secret.txt '*[-_]secret.yaml' '*[-_]secret.yml' '*[-_]secret.json'
  .netrc .npmrc .pypirc .pgpass .htpasswd '*.tfvars' '*.tfvars.json' '*.tfstate' '*.tfstate.*' kubeconfig '*.kubeconfig'
)
# Inside secrets/ and credentials/ any data file or name without an extension may be a secret
# (secrets/db_password.txt, credentials/gcp). Source code there stays visible, because a
# module with that name needs a review. Globs can't say "no dot", hence one per length.
for dir in secrets .secrets credentials .credentials; do
  for ext in txt json yaml yml toml ini conf cfg xml properties env b64 enc asc gpg; do SECRET_NAMES+=("$dir/**/*.$ext"); done
  SECRET_NAMES+=("$dir/**/.*")  # .db_password
  no_dot=''
  for _ in {1..40}; do no_dot+='[!.]'; SECRET_NAMES+=("$dir/**/$no_dot"); done
done
TOOL_FILES=('.claude/**' '.agentic-retrieval/**' 'graphify-out/**')
OWN_FILES=(  # agent-flow's own output: left out without a note
  '.claude/agent-flow-diff/**' '.claude/agent-reports/**' '.claude/codex/**' '.claude/explain-briefs/**' '.claude/observability/**'
  .claude/.verify-completion-pass '.claude/orchestration.*local.md*' '.claude/deep-dive.local.md*' '.claude/research-*.local.md*'
)
SECRETS=(); TOOLS=(); REVIEWABLE=(.); NOT_OWN=()
for g in "${SECRET_NAMES[@]}"; do SECRETS+=(":(icase,glob)**/$g"); REVIEWABLE+=(":(exclude,icase,glob)**/$g"); done
for g in "${TOOL_FILES[@]}"; do TOOLS+=(":(icase,glob)**/$g"); REVIEWABLE+=(":(exclude,icase,glob)**/$g"); done
for g in "${OWN_FILES[@]}"; do NOT_OWN+=(":(exclude,icase,glob)**/$g"); done
for g in "${SECRET_NAMES[@]}"; do NOT_OWN+=(":(exclude,icase,glob)**/$g"); done  # a secret counts as one, wherever it is

is_artifact() {
  case "$1" in
    node_modules/*|*/node_modules/*|.venv/*|venv/*|dist/*|build/*|.next/*|coverage/*|\
    .playwright-mcp/*|explain-out/*|site/*|*.min.js|*.map|*.lock|\
    tmp/*|*/tmp/*|.aider*|*/.aider*|*-results.json|*.patch|*.diff|*.orig|*.rej|\
    _site/*|*/_site/*|_build/*|*/_build/*|htmlcov/*|*/htmlcov/*|.DS_Store|*/.DS_Store|*.log|*.sqlite|*.sqlite3|*.db|.senku/*) return 0 ;;
  esac
  return 1
}

# ---- configured checks (a heuristic: files at the workdir's top level) ----
has() { local f; for f in "$@"; do [[ -e "$f" ]] && return 0; done; return 1; }
npm_script() { [[ -f package.json ]] && grep -Eq "\"$1\"[[:space:]]*:[[:space:]]*\"" package.json; }
make_target() { [[ -f Makefile ]] && grep -Eq "^$1[[:space:]]*:" Makefile; }
py_tool() { [[ -f pyproject.toml ]] && grep -Eq "^\[tool\.$1" pyproject.toml; }
configured_json() {  # $1 = file listing the project's file names
  local tests=false types=false lint=false build=false
  if { npm_script test && ! grep -q 'no test specified' package.json; } || make_target test || make_target check \
    || has pytest.ini tox.ini noxfile.py Cargo.toml || py_tool pytest \
    || grep -Eq '(^|/)(test_[^/]*\.py|[^/]*_test\.(py|go|rb)|[^/]*\.(test|spec)\.[cm]?[jt]sx?|[^/]*_spec\.rb|[^/]*Test\.(java|kt)|test[-_][^/]*\.(sh|js))$' "$1"; then tests=true; fi
  if has tsconfig.json mypy.ini .mypy.ini pyrightconfig.json go.mod Cargo.toml || py_tool mypy || py_tool pyright \
    || npm_script typecheck || npm_script type-check; then types=true; fi
  if has .eslintrc .eslintrc.js .eslintrc.cjs .eslintrc.json .eslintrc.yml .eslintrc.yaml eslint.config.js eslint.config.mjs \
      eslint.config.cjs eslint.config.ts biome.json ruff.toml .ruff.toml .flake8 .pylintrc .golangci.yml .golangci.yaml .rubocop.yml \
    || py_tool ruff || npm_script lint || make_target lint; then lint=true; fi
  if npm_script build || make_target build || has Cargo.toml go.mod pom.xml build.gradle build.gradle.kts; then build=true; fi
  printf '{"tests":%s,"types":%s,"lint":%s,"build":%s}' "$tests" "$types" "$lint" "$build"
}

# ---- outside git ----
if ! TOP=$(git rev-parse --show-toplevel 2>"$TMP/err"); then
  # Any other failure, such as a directory git calls unsafe, must not pass for "no repository".
  grep -q 'not a git repository' "$TMP/err" || die "git can't read $ROOT: $(head -1 "$TMP/err")"
  [[ -z "$BASE$FIX_BASE$WITHHELD_BASE" ]] || die "--base needs a git work tree: $ROOT"
  find . -maxdepth 4 -type f ! -path '*/node_modules/*' > "$TMP/names" 2>/dev/null || true
  printf '{"root":%s,"root_id":"%s","git":false,"tree":"","base":"","changed_count":0,"files_path":"","reviewed_id":"","diff_path":"","scope_id":"","end_id":"","fix_diff_path":"","fix_scope_id":"","fix_end_id":"","fix_changed_count":0,"unreadable":[],"withheld_secrets":0,"withheld_id":"","notes":["not a git work tree: no diff and no content fingerprint"],"configured":%s}\n' \
    "$(json_str "$ROOT")" "$ROOT_ID" "$(configured_json "$TMP/names")"
  exit 0
fi
PREFIX=$(git rev-parse --show-prefix)
INDEX=$(git rev-parse --git-path index)
[[ "$INDEX" == /* ]] || INDEX="$ROOT/$INDEX"
cd "$TOP"

resolve() {  # <object id> <type>: validate a revision argument; never let git guess
  [[ "$1" =~ ^[0-9a-f]{7,64}$ ]] || die "not an object id: $1"
  git rev-parse --verify --quiet "$1^{$2}" || die "no such $2 in this repository: $1"
}

# What the diff leaves out is tracked in lists of "class<TAB>state<TAB>quoted name" lines,
# so that two points in time can be compared. Classes: s = secret-like name, x = tool
# directory, h = edited but flagged assume-unchanged or skip-worktree, m = submodule with uncommitted changes,
# n = untracked nested repository. State is a mode and content hash, never content.
entry() { printf '%s\t%s\t%q\n' "$1" "$2" "$3"; }
file_state() {  # state of a file in the working tree, in the form the index uses
  local mode=100644
  if [[ "$1" == */ ]]; then repo_state "$1"  # git lists a nested repository as one name with a slash
  elif [[ -L "$1" ]]; then echo "120000 $(printf '%s' "$(readlink "$1")" | git hash-object --stdin)"
  elif [[ -f "$1" && -r "$1" ]]; then
    if [[ -x "$1" ]]; then mode=100755; fi
    echo "$mode $(git hash-object -- "$1")"
  elif [[ -e "$1" ]]; then echo unreadable
  else echo absent; fi
}
repo_state() {  # fingerprint of another repository, including its uncommitted files
  (unset GIT_INDEX_FILE; bash "$SELF" --workdir "$TOP/$1" --reviewed "$TMP/empty" 2>/dev/null || echo unreadable) | git hash-object --stdin
}

# Drop withheld names from the index in $GIT_INDEX_FILE and list them in $1.
# Committed ones are in the base too, and would otherwise show as diffs.
sanitize_index() {
  local e p class
  : > "$1"
  for class in s x; do
    if [[ "$class" == s ]]; then git ls-files -s -z -- "${SECRETS[@]}"
    else git ls-files -s -z -- "${TOOLS[@]}" "${NOT_OWN[@]}"; fi > "$TMP/entries"
    while IFS= read -r -d '' e; do
      p="${e#*$'\t'}"; e="${e%%$'\t'*}"  # "<mode> <id> <stage>", then the name
      entry "$class" "${e% *}" "$p" >> "$1"
    done < "$TMP/entries"
  done
  git ls-files -z -- "${SECRETS[@]}" "${TOOLS[@]}" > "$TMP/drop"
  git update-index -z --force-remove --stdin < "$TMP/drop"
}
clean_tree() {  # <treeish> <list>: print the tree without withheld names
  (
    set -e  # bash turns -e off inside $( ); a failed read must not yield an empty tree
    export GIT_INDEX_FILE="$TMP/index.base"
    rm -f "$GIT_INDEX_FILE"
    git read-tree "$1"
    sanitize_index "$2"
    git write-tree
  )
}

# ---- snapshot the working tree ----
: > "$TMP/empty"; : > "$TMP/update"; : > "$TMP/remove"; : > "$TMP/seen"
export GIT_INDEX_FILE="$TMP/index"
# -p keeps the index mtime: git uses it to spot files edited in the same second.
[[ -f "$INDEX" ]] && cp -p "$INDEX" "$GIT_INDEX_FILE"

# Git doesn't look at files flagged assume-unchanged or skip-worktree. The flags are often
# there to keep private local settings out of commits, so report such edits, don't show them.
# (A file, not grep -q: that stops reading early, which pipefail turns into "no match".)
git ls-files -v | grep '^[a-zS]' > "$TMP/flags" || true
if [[ -s "$TMP/flags" ]]; then
  git ls-files -v -z > "$TMP/entries"
  while IFS= read -r -d '' e; do
    p="${e:2}"
    case "$e" in
      S*) [[ -e "$p" || -L "$p" ]] || continue ;;  # not checked out (sparse checkout)
      [a-z]*) ;;
      *) continue ;;
    esac
    printf '%s\0' "$p" >&3; printf '%q\n' "$p" >&4
  done < "$TMP/entries" 3> "$TMP/flagged" 4> "$TMP/flagged.names"
  (
    export GIT_INDEX_FILE="$TMP/index.flags"
    cp -p "$TMP/index" "$GIT_INDEX_FILE"
    git update-index -z --no-assume-unchanged --stdin < "$TMP/flagged"
    git update-index -z --no-skip-worktree --stdin < "$TMP/flagged"
    git ls-files -z -m
  ) > "$TMP/entries"
  while IFS= read -r -d '' p; do
    if grep -qxF -- "$(printf '%q' "$p")" "$TMP/flagged.names"; then entry h "$(file_state "$p")" "$p" >> "$TMP/seen"; fi
  done < "$TMP/entries"
fi

changed() { git ls-files -z -m -o --exclude-standard -- "$@" > "$TMP/entries"; }  # modified, deleted and untracked
changed "${SECRETS[@]}"
while IFS= read -r -d '' p; do entry s "$(file_state "$p")" "$p" >> "$TMP/seen"; done < "$TMP/entries"
changed "${TOOLS[@]}" "${NOT_OWN[@]}"
while IFS= read -r -d '' p; do entry x "$(file_state "$p")" "$p" >> "$TMP/seen"; done < "$TMP/entries"
changed "${REVIEWABLE[@]}"
while IFS= read -r -d '' p; do
  if [[ "$p" == */ ]]; then entry n "$(repo_state "$p")" "$p" >> "$TMP/seen"
  # A tracked file that became a directory must be removed, not updated.
  elif [[ -d "$p" && ! -L "$p" && ! -e "$p/.git" ]]; then printf '%s\0' "$p" >> "$TMP/remove"
  else printf '%s\0' "$p" >> "$TMP/update"; fi
done < "$TMP/entries"
git update-index -z --force-remove --stdin < "$TMP/remove"
git update-index -z --add --remove --replace --stdin < "$TMP/update" || die "could not snapshot the working tree"
sanitize_index "$TMP/withheld"
TREE=$(git write-tree) || die "could not write the snapshot tree"
git ls-files -s -z > "$TMP/entries"
unset GIT_INDEX_FILE

# The tree holds only the commit a submodule is at.
while IFS= read -r -d '' e; do
  [[ "$e" == 160000* ]] || continue
  p="${e#*$'\t'}"
  [[ -e "$p/.git" ]] || continue
  if ! DIRTY=$(git -C "$p" status --porcelain --ignore-submodules=none 2>/dev/null) || [[ -n "$DIRTY" ]]; then
    entry m "$(repo_state "$p")" "$p" >> "$TMP/seen"
  fi
done < "$TMP/entries"

# The state in the working tree replaces the one in the index.
cat "$TMP/withheld" "$TMP/seen" | awk -F '\t' '{ state[$1 FS $3]=$2 }
  END { for (k in state) if (state[k] != "absent") { split(k, a, FS); print a[1] FS state[k] FS a[2] } }' | sort > "$TMP/now"
WITHHELD_ID=$(git hash-object -w --stdin < "$TMP/now")

# Hash mode + content of every file named in $1 (git-quoted, one per line).
reviewed_id() {
  git ls-tree -r --full-tree "$TREE" > "$TMP/tree"
  awk -F '\t' 'FILENAME==ARGV[1] { id[$2]=$1; next } { print (($0 in id) ? id[$0] : "absent") "\t" $0 }' "$TMP/tree" "$1" | git hash-object --stdin
}

if [[ -n "$REVIEWED" ]]; then
  RID=$(reviewed_id "$REVIEWED")
  CHANGED=""
  # The list is named <base>-<tree>.files, so it says which tree it was made from.
  THEN="${REVIEWED##*-}"; THEN="${THEN%.files}"
  if [[ "$THEN" =~ ^[0-9a-f]{12}$ ]] && THEN=$(git rev-parse --verify --quiet "$THEN^{tree}"); then
    git diff-tree -r --name-only --no-renames "$THEN" "$TREE" > "$TMP/differs"
    while IFS= read -r p; do CHANGED+="${CHANGED:+,}$(json_str "$p")"; done < <(
      awk 'FILENAME==ARGV[1] { listed[$0]; next } ($0 in listed) && n++ < 10' "$REVIEWED" "$TMP/differs")
  fi
  printf '{"root":%s,"root_id":"%s","git":true,"tree":"%s","reviewed_id":"%s","changed_reviewed":[%s],"withheld_id":"%s"}\n' \
    "$(json_str "$ROOT")" "$ROOT_ID" "$TREE" "$RID" "$CHANGED" "$WITHHELD_ID"
  exit 0
fi

# ---- bases ----
NOTES=""
note() { NOTES+="${NOTES:+,}$(json_str "$1")"; echo "# Note: $1" >> "$TMP/notes"; }
: > "$TMP/notes"

# DEFAULT: the merge base with the remote default branch, else HEAD, else the empty tree.
DEFAULT=""; FROM_HEAD=false
if git rev-parse --verify --quiet HEAD >/dev/null; then
  for ref in "$(git symbolic-ref --quiet refs/remotes/origin/HEAD || true)" refs/remotes/origin/main refs/remotes/origin/master; do
    [[ -n "$ref" ]] || continue
    if DEFAULT=$(git merge-base HEAD "$ref" 2>/dev/null); then break; fi
  done
  if [[ -z "$DEFAULT" ]]; then DEFAULT=$(git rev-parse HEAD); FROM_HEAD=true; fi
else
  DEFAULT=$(git hash-object -t tree -w --stdin < /dev/null)
fi
if [[ -n "$BASE" ]]; then BASE_REV=$(resolve "$BASE" tree); else
  BASE_REV="$DEFAULT"
  [[ "$FROM_HEAD" == false ]] || note "no remote default branch found, so the change is measured from HEAD: commits already on this branch are not in the diff"
fi
BASE_TREE=$(clean_tree "$BASE_REV" "$TMP/before")
FIX_TREE=""
if [[ -n "$FIX_BASE" ]]; then FIX_REV=$(resolve "$FIX_BASE" tree); FIX_TREE=$(clean_tree "$FIX_REV" "$TMP/unused"); fi

# ---- what the diff leaves out ----
if [[ -n "$WITHHELD_BASE" ]]; then
  WITHHELD_REV=$(resolve "$WITHHELD_BASE" blob)
  git cat-file blob "$WITHHELD_REV" > "$TMP/before"
elif [[ -n "$BASE" && "$(git cat-file -t "$BASE")" == tree ]]; then
  # A snapshot tree doesn't tell which secrets existed, so count all of them; the other
  # files are compared with the default base.
  clean_tree "$DEFAULT" "$TMP/before" > /dev/null
  awk -F '\t' '$1 != "s"' "$TMP/before" > "$TMP/before.x"; mv "$TMP/before.x" "$TMP/before"
fi
awk -F '\t' 'FILENAME==ARGV[1] { old[$1 FS $3]=$2; next } { now[$1 FS $3]=$2 }
  END { for (k in now) if (!(k in old) || old[k] "" != now[k] "") print k; for (k in old) if (!(k in now)) print k }' \
  "$TMP/before" "$TMP/now" > "$TMP/left_out"
left_out() { awk -F '\t' -v c="$1" '$1 == c { n++ } END { print n+0 }' "$TMP/left_out"; }
WITHHELD=$(left_out s)
n=$(left_out x); [[ "$n" -eq 0 ]] || note "$n new, changed or deleted file(s) under .claude/, .agentic-retrieval/ or graphify-out/ are not reviewed"
n=$(left_out h); [[ "$n" -eq 0 ]] || note "$n edited file(s) are not reviewed, because git is told to ignore edits to them (assume-unchanged or skip-worktree)"
n=$(left_out n); [[ "$n" -eq 0 ]] || note "$n untracked nested git repositories are not reviewed"
n=$(left_out m); [[ "$n" -eq 0 ]] || note "$n submodule(s) have uncommitted changes that are not reviewed"
n=$(git diff-tree -r --raw --no-renames --ignore-submodules=none "$BASE_TREE" "$TREE" | awk '$2 == "160000" { n++ } END { print n+0 }')
[[ "$n" -eq 0 ]] || note "$n submodule(s) point to another commit: the diff shows the commit ids, not the code"

# ---- diffs ----
(umask 077; mkdir -p "$OUT")
place() {  # <temporary file> <target>: never write through a link that the repository planted
  [[ ! -d "$2" ]] || die "$2 is a directory"
  chmod 600 "$1"; mv -f "$1" "$2"
}
if [[ "$OWN_OUT" == true ]]; then echo '*' > "$TMP/gitignore"; place "$TMP/gitignore" "$OUT/.gitignore"; fi
MAX_FILE_BYTES="${AGENT_FLOW_CODEX_MAX_FILE_BYTES:-100000}"
MAX_DIFF_CHARS="${AGENT_FLOW_CODEX_MAX_DIFF_CHARS:-800000}"
[[ "$MAX_FILE_BYTES" =~ ^[0-9]+$ ]] || die "AGENT_FLOW_CODEX_MAX_FILE_BYTES is not a number"
[[ "$MAX_DIFF_CHARS" =~ ^[0-9]+$ ]] || die "AGENT_FLOW_CODEX_MAX_DIFF_CHARS is not a number"
# diff-tree is plumbing: unlike git diff it doesn't read most of the user's diff.* settings.
diff_tree() {
  git diff-tree -r -M -l1000 --no-ext-diff --no-textconv --no-color --ignore-submodules=none --submodule=short \
    --src-prefix=a/ --dst-prefix=b/ "$@"
}

# Put the number that each line has in the new file before it; a removed line gets none. Reviewers read the diff with
# a tool that numbers the lines of the diff file, and cited those. The counts in a hunk's header say where it ends, so
# content that looks like a header stays content.
number_lines() {
  awk '
    old <= 0 && new <= 0 && /^@@ -[0-9]+(,[0-9]+)? \+[0-9]+(,[0-9]+)? @@/ {
      split($2, o, ","); split($3, n, ",")
      old = ($2 ~ /,/) ? o[2] + 0 : 1; new = ($3 ~ /,/) ? n[2] + 0 : 1; at = substr(n[1], 2) + 0
      print; next
    }
    (old > 0 || new > 0) && /^[+ ]/ { printf "%6d %s\n", at++, $0; new--; if (/^ /) old--; next }
    (old > 0 || new > 0) && /^-/ { printf "%6s %s\n", "", $0; old--; next }
    { print }
  '
}

write_diff() {  # <base tree> <diff file> <list of files without text>; sets SCOPE and END
  local from="$1" file="$2" list="$3" e p size shown
  : > "$TMP/omit"; : > "$TMP/omit.txt"; : > "$list"
  # A rename is not an addition: leaving out its new name would show the old file as deleted.
  # One git call for all sizes: a call per file takes minutes when thousands are added.
  : > "$TMP/added"
  diff_tree --raw -z --diff-filter=A "$from" "$TREE" > "$TMP/entries"
  while IFS= read -r -d '' e && IFS= read -r -d '' p; do
    printf '%s\0' "$p" >> "$TMP/added"
    e="${e% A}"; echo "${e##* }"
  done < "$TMP/entries" | git cat-file --batch-check='%(objectsize)' > "$TMP/sizes"
  shopt -s nocasematch
  while IFS= read -r -d '' p && read -r size <&3; do
    [[ "$size" =~ ^[0-9]+$ ]] || size=0  # a submodule has no blob
    if is_artifact "$p"; then printf '#   %q (artifact path)\n' "$p" >> "$TMP/omit.txt"
    elif [[ "$size" -gt "$MAX_FILE_BYTES" ]]; then printf '#   %q (%s bytes)\n' "$p" "$size" >> "$TMP/omit.txt"
    else continue; fi
    printf '%s\0' "$p" >> "$TMP/omit"
  done < "$TMP/added" 3< "$TMP/sizes"
  shopt -u nocasematch
  shown="$TREE"
  if [[ -s "$TMP/omit" ]]; then
    shown=$(
      set -e
      export GIT_INDEX_FILE="$TMP/index.shown"
      rm -f "$GIT_INDEX_FILE"
      git read-tree "$TREE"
      git update-index -z --force-remove --stdin < "$TMP/omit"
      git write-tree
    )
    cat "$TMP/omit" >> "$list"
  fi
  # Binary files, and text that .gitattributes marks as -diff or binary.
  diff_tree --numstat -z --no-renames --diff-filter=d "$from" "$shown" > "$TMP/numstat"
  while IFS= read -r -d '' p; do
    [[ "$p" == $'-\t-\t'* ]] || continue
    p="${p#$'-\t-\t'}"
    printf '#   %q (git shows no text diff)\n' "$p" >> "$TMP/omit.txt"
    printf '%s\0' "$p" >> "$list"
  done < "$TMP/numstat"
  {
    echo "# base $from tree $TREE"
    [[ "$WITHHELD" -eq 0 ]] || echo "# $WITHHELD changed file(s) with secret-like names are withheld and not part of this review."
    cat "$TMP/notes"
    if [[ -s "$TMP/omit.txt" ]]; then
      echo "# Changed files without a text diff (read them directly if relevant):"
      cat "$TMP/omit.txt"
    fi
    # The cap counts the numbered text, which is what reviewers and Codex read.
    diff_tree -p "$from" "$shown" | number_lines > "$TMP/body"
    size=$(wc -c < "$TMP/body" | tr -d ' ')
    if [[ "$size" -gt "$MAX_DIFF_CHARS" ]]; then
      echo "# Full diff omitted: $size chars exceeds the $MAX_DIFF_CHARS-char cap. Read the files listed below directly and review their changes."
      diff_tree --stat=200 "$from" "$shown"
      : > "$TMP/stat_only"
    else
      echo "# The number before a line is its line in the file. Cite that one; removed lines have none."
      cat "$TMP/body"
    fi
  } > "$TMP/diff"
  # dispatch-codex-review.sh checks both ids, so change them together.
  SCOPE=$(git hash-object --stdin < "$TMP/diff")
  END=$(echo "end $SCOPE" | git hash-object --stdin)
  { echo "# scope_id: $SCOPE"; cat "$TMP/diff"; echo "# end_id: $END"; } > "$TMP/final"
  place "$TMP/final" "$file"
}

NAME="${BASE_TREE:0:12}-${TREE:0:12}"
DIFF_PATH="$OUT/$NAME.diff"
FILES_PATH="$OUT/$NAME.files"
diff_tree --name-only --no-renames "$BASE_TREE" "$TREE" > "$TMP/files"
CHANGED_COUNT=$(wc -l < "$TMP/files" | tr -d ' ')
RID=$(reviewed_id "$TMP/files")
place "$TMP/files" "$FILES_PATH"
write_diff "$BASE_TREE" "$DIFF_PATH" "$TMP/unreadable"; SCOPE_ID="$SCOPE"; END_ID="$END"

FIX_DIFF_PATH=""; FIX_SCOPE_ID=""; FIX_END_ID=""; FIX_COUNT=0
if [[ -n "$FIX_TREE" ]]; then
  FIX_DIFF_PATH="$OUT/${FIX_TREE:0:12}-${TREE:0:12}.diff"
  FIX_COUNT=$(diff_tree --name-only --no-renames "$FIX_TREE" "$TREE" | wc -l | tr -d ' ')
  write_diff "$FIX_TREE" "$FIX_DIFF_PATH" "$TMP/unused"; FIX_SCOPE_ID="$SCOPE"; FIX_END_ID="$END"
fi

# ---- report ----
json_list() {  # <max>: NUL-separated names on stdin -> the first <max> as JSON strings
  local p n=0 out=""
  while IFS= read -r -d '' p; do
    n=$((n+1)); [[ "$n" -le "$1" ]] || continue
    out+="${out:+,}$(json_str "$p")"
  done
  printf '%s' "$out"
}
n=$(tr -dc '\000' < "$TMP/unreadable" | wc -c | tr -d ' ')
[[ "$n" -eq 0 ]] || note "the diff can't show the content of $n changed file(s), because they are binary, marked as such, artifacts or too large$([[ "$n" -le 50 ]] || echo '; only the first 50 are named in unreadable, the diff file names all')"
[[ ! -e "$TMP/stat_only" ]] || note "the diff exceeds the size cap: reviewers got a file list instead"

git ls-tree -r --name-only --full-tree "$TREE" -- ${PREFIX:+"$PREFIX"} > "$TMP/names"
cd "$ROOT"
{
  printf '{"root":%s,"root_id":"%s","git":true,"tree":"%s","base":"%s",' "$(json_str "$ROOT")" "$ROOT_ID" "$TREE" "$BASE_TREE"
  printf '"changed_count":%s,"files_path":%s,"reviewed_id":"%s",' "$CHANGED_COUNT" "$(json_str "$FILES_PATH")" "$RID"
  printf '"diff_path":%s,"scope_id":"%s","end_id":"%s",' "$(json_str "$DIFF_PATH")" "$SCOPE_ID" "$END_ID"
  printf '"fix_diff_path":%s,"fix_scope_id":"%s","fix_end_id":"%s","fix_changed_count":%s,' "$(json_str "$FIX_DIFF_PATH")" "$FIX_SCOPE_ID" "$FIX_END_ID" "$FIX_COUNT"
  printf '"unreadable":[%s],"withheld_secrets":%s,"withheld_id":"%s",' "$(json_list 50 < "$TMP/unreadable")" "$WITHHELD" "$WITHHELD_ID"
  printf '"notes":[%s],"configured":%s}\n' "$NOTES" "$(configured_json "$TMP/names")"
} > "$TMP/json"
# File names that aren't UTF-8 would make invalid JSON. Some iconv versions drop the
# bytes as asked and still exit 1, so look at the output, not at the exit code.
iconv -f UTF-8 -t UTF-8 -c "$TMP/json" > "$TMP/json.utf8" 2>/dev/null || true
if [[ -s "$TMP/json.utf8" ]]; then cat "$TMP/json.utf8"; else cat "$TMP/json"; fi
