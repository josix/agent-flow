#!/bin/bash
# test-workdir-probe.sh — tests for workdir-probe.sh in throwaway repositories.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$SCRIPT_DIR/workdir-probe.sh"
FAILED=0
WORK=$(mktemp -d)
WORK=$(cd "$WORK" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

ok() { echo "  ✓ $1"; }
bad() { echo "  ✗ $1"; FAILED=$((FAILED+1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
# get <json> <field>: print a field; strings raw, everything else as JSON.
get() { node -e 'const v=JSON.parse(process.argv[1])[process.argv[2]]; process.stdout.write(typeof v==="string"?v:JSON.stringify(v))' "$1" "$2"; }
# files <json>: the names in files_path as a JSON array, without git's quoting.
files() {
  node -e 'const t=require("fs").readFileSync(JSON.parse(process.argv[1]).files_path,"latin1").split("\n").filter(Boolean)
    const plain=s=>s[0]!=="\""?s:s.slice(1,-1).replace(/\\([0-7]{3}|.)/g,(m,c)=>c.length===3?String.fromCharCode(parseInt(c,8)):({n:"\n",t:"\t",r:"\r"}[c]||c))
    process.stdout.write(JSON.stringify(t.map(s=>Buffer.from(plain(s),"latin1").toString("utf8"))))' "$1"
}
is() { if [[ "$1" == "$2" ]]; then return 0; fi; echo "    expected [$2], got [$1]"; return 1; }
contains() { grep -qF -- "$2" "$1"; }
lacks() { ! grep -qF -- "$2" "$1"; }
fails_with() {  # <text> <probe args...>: exits non-zero, explains itself, prints no JSON
  local want="$1" out; shift
  if out=$(bash "$PROBE" "$@" 2>"$WORK/err"); then return 1; fi
  [[ -z "$out" ]] && contains "$WORK/err" "$want"
}
new_repo() {
  mkdir -p "$1"; git init -q -b main "$1"
  git -C "$1" config user.email t@t; git -C "$1" config user.name t
}
commit() { git -C "$1" add -A -f; git -C "$1" commit -qm c; }

echo "Test 1: tree-to-tree diff covers new, changed and deleted files"
R="$WORK/re po"; new_repo "$R"
printf 'one\n' > "$R/a.txt"; printf 'gone\n' > "$R/del.txt"; printf 'ignored\n' > "$R/.gitignore"; commit "$R"
printf 'old clutter\n' > "$R/clutter.md"
BEFORE=$(git -C "$R" status --porcelain)
START=$(bash "$PROBE" --workdir "$R"); T0=$(get "$START" tree)
printf 'two\n' >> "$R/a.txt"; rm "$R/del.txt"; printf 'NEW_LINE\n' > "$R/né w\"q.ts"; printf 'x\n' > "$R/ignored"
P=$(bash "$PROBE" --workdir "$R" --base "$T0"); D=$(get "$P" diff_path)
check "changed files, with odd names" is "$(files "$P")" '["a.txt","del.txt","né w\"q.ts"]'
check "a new file is added, not deleted" contains "$D" "+NEW_LINE"
check "pre-existing clutter is not in the diff" lacks "$D" "clutter"
check "default --out" is "${D%/*}" "$R/.claude/agent-flow-diff"
check "scope_id is the first line" is "$(head -1 "$D")" "# scope_id: $(get "$P" scope_id)"
check "the real index is untouched" is "$(git -C "$R" diff --cached --name-only)" ""
check "the status before was plain" is "$BEFORE" "?? clutter.md"
check "root" is "$(get "$P" root)" "$R"
check "root_id is dev:inode" is "$(get "$P" root_id)" "$(node -e 'const s=require("fs").statSync(process.argv[1]);process.stdout.write(s.dev+":"+s.ino)' "$R")"
T1=$(get "$P" tree)
printf 'three\n' >> "$R/a.txt"
P=$(bash "$PROBE" --workdir "$R" --base "$T0" --fix-base "$T1"); F=$(get "$P" fix_diff_path)
check "the fix diff has only the last round" is "$(grep -cE '^ *[0-9]* [+-][a-zA-Z]' "$F")" 1
check "the fix diff has its own scope_id" is "$(head -1 "$F")" "# scope_id: $(get "$P" fix_scope_id)"
P=$(bash "$PROBE" --workdir "$R" --base "$T0" --fix-base "$(get "$P" tree)")
check "no change since the last round" is "$(get "$P" fix_changed_count)" 0

echo "Test 2: same-second, same-size edits and special index states"
R="$WORK/racy"; new_repo "$R"; printf 'aaa\n' > "$R/f"; printf 'd\n' > "$R/swap"; commit "$R"
T0=$(get "$(bash "$PROBE" --workdir "$R")" tree)
# Same size and time as the indexed version: only the index file's own time gives it away.
git -C "$R" config core.trustctime false
touch -t 202001010000 "$R/f"; git -C "$R" update-index --refresh > /dev/null
printf 'bbb\n' > "$R/f"; touch -t 202001010000 "$R/f" "$R/.git/index"
check "racy edit is seen" is "$(files "$(bash "$PROBE" --workdir "$R" --base "$T0")")" '["f"]'
rm "$R/swap"; mkdir "$R/swap"; printf 'x\n' > "$R/swap/in"; printf 'ita\n' > "$R/ita"; git -C "$R" add -N ita
mkdir "$R/nested"; git init -q "$R/nested"; printf 'n\n' > "$R/nested/n"
P=$(bash "$PROBE" --workdir "$R" --base "$T0")
check "file replaced by a directory, intent-to-add" is "$(files "$P")" '["f","ita","swap","swap/in"]'
check "a nested repository is noted" is "$(get "$P" notes | grep -c 'nested git')" 1

echo "Test 3: secrets and tool directories never reach the diff (C2, N1, N5)"
R="$WORK/secrets"; new_repo "$R"
printf 'TOPSECRET_OLD\n' | tee "$R/OLD.Env" > "$R/.env"; printf 'k\n' > "$R/a.txt"; mkdir "$R/.claude"; printf 'c\n' > "$R/.claude/CLAUDE.md"; commit "$R"
T0=$(get "$(bash "$PROBE" --workdir "$R")" tree)
printf 'TOPSECRET_NEW\n' | tee "$R/OLD.Env" > "$R/.env"
for f in PROD.ENV Deploy.PEM id_rsa_x Credentials.json secrets.yml .envrc a.p12 B.PFX .netrc authorized_keys service-account.json Service_Account.json .env.example secrets.py; do printf 'TOPSECRET\n' > "$R/$f"; done
mkdir "$R/.agentic-retrieval" "$R/graphify-out"; printf 'CACHE\n' | tee "$R/.agentic-retrieval/i" "$R/graphify-out/g" > "$R/.claude/CLAUDE.md"
printf 'public\n' > "$R/envelope.ts"
for cap in 800000 10; do
  for base in "$T0" "$(git -C "$R" rev-parse HEAD)"; do
    P=$(AGENT_FLOW_CODEX_MAX_DIFF_CHARS=$cap bash "$PROBE" --workdir "$R" --base "$base"); D=$(get "$P" diff_path)
    if grep -qiE 'TOPSECRET|CACHE|p12|pfx|netrc|authorized|service.account|\.env|\.pem|id_rsa|credentials|secrets\.|\.claude/|graphify|agentic' <(tail -n +2 "$D" | grep -v "^# Note: "; cat "$(get "$P" files_path)"); then
      bad "leak with cap $cap"; else ok "nothing leaks with cap $cap and base ${base:0:7}"; fi
  done
done
check "withheld secrets are counted" is "$(get "$P" withheld_secrets)" 16
check "the count is in the diff" contains "$D" "16 changed file(s) with secret-like names are withheld"
check "the public file stays" is "$(files "$P")" '["envelope.ts"]'
check "edits in tool directories are noted" is "$(get "$P" notes | grep -c 'not reviewed')" 1
git -C "$R" checkout -qb topic; git -C "$R" update-ref refs/remotes/origin/main main
git -C "$R" rm -q --cached .env OLD.Env; git -C "$R" commit -qm 'drop env'
check "a committed secret's removal doesn't show its content" lacks "$(get "$(bash "$PROBE" --workdir "$R")" diff_path)" TOPSECRET
if git -C "$R" cat-file -e "$(git -C "$R" hash-object --stdin <<< TOPSECRET)" 2>/dev/null; then bad "a secret was written to the object store"; else ok "secrets are not written to the object store"; fi

echo "Test 4: size limits"
R="$WORK/sizes"; new_repo "$R"; printf 'x\n' > "$R/a"; commit "$R"
head -c 200000 /dev/zero | tr '\0' 'a' > "$R/big.txt"; mkdir "$R/dist"; printf 'BUNDLE\n' > "$R/dist/o.js"; printf 'small change\n' > "$R/keep.txt"
P=$(bash "$PROBE" --workdir "$R"); D=$(get "$P" diff_path)
check "big files are listed by size" contains "$D" "big.txt (200000 bytes)"
check "artifacts are listed by name" contains "$D" "dist/o.js (artifact path)"
check "artifact content is left out" lacks "$D" BUNDLE
check "small files are inlined" contains "$D" "+small change"
check "all are counted as changed" is "$(files "$P")" '["big.txt","dist/o.js","keep.txt"]'
P=$(AGENT_FLOW_CODEX_MAX_DIFF_CHARS=10 bash "$PROBE" --workdir "$R"); D=$(get "$P" diff_path)
check "over the cap only --stat is left" contains "$D" "keep.txt |"
check "over the cap there is no content" lacks "$D" "+small change"
check "the fallback is noted" is "$(get "$P" notes | grep -c 'size cap')" 1

# The cap counts the numbered text: it is what reviewers read, and numbering adds 7 chars to each line.
R="$WORK/cap"; new_repo "$R"; printf 'x\n' > "$R/a"; commit "$R"
for i in $(seq 1 40); do printf 'line %s\n' "$i"; done > "$R/n.txt"
P=$(bash "$PROBE" --workdir "$R"); D=$(get "$P" diff_path)
NUMBERED=$(sed -n '/^# The number before a line/,$p' "$D" | sed '1d;$d' | wc -c | tr -d ' ')
PLAIN=$((NUMBERED - 7 * 40))  # the 40 added lines each gain "%6d "
check "numbering makes the text longer" test "$NUMBERED" -gt "$PLAIN"
P=$(AGENT_FLOW_CODEX_MAX_DIFF_CHARS=$NUMBERED bash "$PROBE" --workdir "$R"); D=$(get "$P" diff_path)
check "a diff of exactly the cap is shown" contains "$D" "+line 40"
check "and does not note a size cap" is "$(get "$P" notes | grep -c 'size cap')" 0
P=$(AGENT_FLOW_CODEX_MAX_DIFF_CHARS=$((NUMBERED - 1)) bash "$PROBE" --workdir "$R"); D=$(get "$P" diff_path)
check "one char over the cap, only --stat is left" contains "$D" "n.txt |"
check "one char over the cap, there is no content" lacks "$D" "+line 40"
check "one char over the cap, the fallback is noted" is "$(get "$P" notes | grep -c 'size cap')" 1
P=$(AGENT_FLOW_CODEX_MAX_DIFF_CHARS=$PLAIN bash "$PROBE" --workdir "$R"); D=$(get "$P" diff_path)
check "a diff under the cap only before numbering falls back" lacks "$D" "+line 40"

echo "Test 4b: numbering of hunks with omitted counts"
R="$WORK/numbers"; new_repo "$R"; printf 'a\n' > "$R/f1"; printf 'c\n' > "$R/f2"; commit "$R"
printf 'b\n' > "$R/f1"; printf 'd\n' > "$R/f2"; printf 'new\n' > "$R/f3"
P=$(bash "$PROBE" --workdir "$R"); D=$(get "$P" diff_path)
check "the header line explains the numbers" contains "$D" "# The number before a line is its line in the file. Cite that one; removed lines have none."
check "a hunk header without counts is kept" contains "$D" "@@ -1 +1 @@"
check "a one-line addition has no old count" contains "$D" "@@ -0,0 +1 @@"
check "an added line is numbered" contains "$D" "     1 +b"
check "a removed line has no number" contains "$D" "       -a"
check "the second file's added line is numbered from its hunk" contains "$D" "     1 +d"
check "the next file's header is not taken for a removed line" contains "$D" "--- a/f2"
check "and gets no number" lacks "$D" " --- a/f2"
check "a new file's line is numbered" contains "$D" "     1 +new"
R="$WORK/many"; new_repo "$R"; printf 'x\n' > "$R/a"; commit "$R"; mkdir "$WORK/count" "$R/sub"
new_repo "$R/sub"; printf 's\n' > "$R/sub/s"; commit "$R/sub"; git -C "$R" add sub 2>/dev/null  # has no size
printf '#!/bin/sh\necho x >> "%s"\nexec "%s" "$@"\n' "$WORK/count/n" "$(type -P git)" > "$WORK/count/git"; chmod +x "$WORK/count/git"
git_calls() { : > "$WORK/count/n"; P=$(PATH="$WORK/count:$PATH" bash "$PROBE" --workdir "$R"); wc -l < "$WORK/count/n" | tr -d ' '; }
head -c 200000 /dev/zero | tr '\0' 'a' > "$R/"$'p\nbig'; FEW=$(git_calls)
for i in {1..60}; do printf 'n\n' > "$R/n$i"; done
check "60 more added files need no more git calls" is "$(git_calls)" "$FEW"
D=$(get "$(bash "$PROBE" --workdir "$R")" diff_path)
check "sizes stay with their files next to a submodule and an odd name" is "$(grep -c ' bytes)$' "$D") $(grep -cF "'p\nbig' (200000 bytes)" "$D")" "1 1"

echo "Test 5: freshness looks at the reviewed files only (C3)"
R="$WORK/fresh"; new_repo "$R"; printf 'x\n' > "$R/a"; printf 'x\n' > "$R/b"; commit "$R"
printf 'y\n' > "$R/a"; printf 'n\n' > "$R/new"; rm "$R/b"
P=$(bash "$PROBE" --workdir "$R"); RID=$(get "$P" reviewed_id); FILES=$(get "$P" files_path)
again() { bash "$PROBE" --workdir "$R" --reviewed "$FILES"; }
check "unchanged files give the same id" is "$(get "$(again)" reviewed_id)" "$RID"
printf 'cov\n' > "$R/coverage.out"; A=$(again)
check "a new artifact keeps the id" is "$(get "$A" reviewed_id)" "$RID"
if [[ "$(get "$A" tree)" != "$(get "$P" tree)" ]]; then ok "the tree shows the artifact"; else bad "the tree hides the artifact"; fi
changed_reviewed() { get "$(again)" changed_reviewed; }
check "no reviewed file changed" is "$(changed_reviewed)" '[]'
printf 'z\n' > "$R/a"; check "a changed reviewed file is named, a new artifact is not" is "$(changed_reviewed)" '["a"]'; printf 'y\n' > "$R/a"
differs() { if [[ "$(get "$(again)" reviewed_id)" != "$RID" ]]; then ok "$1"; else bad "$1"; fi; }
printf 'z\n' > "$R/a"; differs "an edited file changes the id"; printf 'y\n' > "$R/a"
chmod +x "$R/a"; differs "a mode change changes the id"; chmod -x "$R/a"
rm "$R/new"; differs "a deleted file changes the id"; printf 'n\n' > "$R/new"
for i in {10..22}; do printf 'n\n' > "$R/m$i"; done; LISTED="$FILES"; FILES=$(get "$(bash "$PROBE" --workdir "$R")" files_path); rm "$R"/m*
check "at most ten are named" is "$(node -e 'process.stdout.write(String(JSON.parse(process.argv[1]).length))' "$(changed_reviewed)")" 10; FILES="$LISTED"
printf 'x\n' > "$R/b"; differs "a restored file changes the id"; rm "$R/b"
check "undoing it all restores the id" is "$(get "$(again)" reviewed_id)" "$RID"

echo "Test 6: default base, subdirectories, worktrees, no commits, outside git"
R="$WORK/base"; new_repo "$R"; printf 'x\n' > "$R/a"; commit "$R"
git -C "$R" update-ref refs/remotes/origin/main main; git -C "$R" checkout -qb topic; printf 'committed\n' > "$R/c"; commit "$R"; printf 'loose\n' > "$R/l"
check "default base is the merge base" is "$(files "$(bash "$PROBE" --workdir "$R")")" '["c","l"]'
mkdir -p "$R/pkg"; printf '{"scripts":{"test":"jest"}}\n' > "$R/pkg/package.json"
P=$(bash "$PROBE" --workdir "$R/pkg")
check "a subdirectory is its own root" is "$(get "$P" root)" "$R/pkg"
check "its checks are detected there" is "$(get "$P" configured)" '{"tests":true,"types":false,"lint":false,"build":false}'
git -C "$R" worktree add -q "$WORK/wt" -b wt; printf 'w\n' > "$WORK/wt/w"
P=$(cd "$R" && bash "$PROBE" --workdir "$WORK/wt" --base "$(git -C "$R" rev-parse HEAD)")
check "a linked worktree, probed from elsewhere" is "$(get "$P" root) $(files "$P")" "$WORK/wt [\"w\"]"
P=$(GIT_DIR="$WORK/racy/.git" bash "$PROBE" --workdir "$WORK/wt" --base "$(git -C "$R" rev-parse HEAD)" 2>&1 || true)
check "an inherited GIT_DIR is ignored" is "${P:+$(files "$P" 2>/dev/null || true)}" '["w"]'
R="$WORK/unborn"; new_repo "$R"; printf 'x\n' > "$R/a"
check "a repository without commits" is "$(files "$(bash "$PROBE" --workdir "$R")")" '["a"]'
mkdir "$WORK/plain"; printf 'import x\n' > "$WORK/plain/test_a.py"
P=$(bash "$PROBE" --workdir "$WORK/plain")
check "outside git" is "$(get "$P" git) $(get "$P" root) $(get "$P" tree)" "false $WORK/plain "
check "outside git the checks are still detected" is "$(get "$P" configured)" '{"tests":true,"types":false,"lint":false,"build":false}'

echo "Test 7: user git config can't change the diff"
R="$WORK/config"; new_repo "$R"; printf 'x\n' > "$R/a.txt"; commit "$R"; printf 'y\n' > "$R/a.txt"
git -C "$R" config diff.external "touch $WORK/pwned"; git -C "$R" config diff.noprefix true; git -C "$R" config color.ui always
D=$(get "$(bash "$PROBE" --workdir "$R")" diff_path)
check "plain diff" contains "$D" "diff --git a/a.txt b/a.txt"
check "no external diff ran" test ! -e "$WORK/pwned"

echo "Test 8: bad input fails visibly"
check "relative workdir" fails_with "absolute path" --workdir .
check "missing workdir" fails_with "not a directory" --workdir "$WORK/nope"
check "no workdir" fails_with "required" --out /tmp
check "base that is an option" fails_with "not an object id" --workdir "$R" --base "--output=x"
check "base that is a branch" fails_with "not an object id" --workdir "$R" --base main
check "unknown base" fails_with "no such tree" --workdir "$R" --base 1234567
check "unknown fix base" fails_with "no such tree" --workdir "$R" --fix-base 1234567
check "missing reviewed list" fails_with "not found" --workdir "$R" --reviewed "$WORK/nope"
check "unknown flag" fails_with "unknown argument" --workdir "$R" --wat

echo "Test 9: what the diff can't show is never silent"
noted() { if get "$P" notes | grep -qF -- "$1"; then return 0; fi; echo "    notes: $(get "$P" notes)"; return 1; }
quiet() { is "$(get "$P" notes)" '[]'; }
probe() { P=$(bash "$PROBE" --workdir "$R" "$@"); D=$(get "$P" diff_path); }
start() { probe; T0=$(get "$P" tree); W0=$(get "$P" withheld_id); }  # remember the state before a change
since() { probe --base "$T0" --withheld-base "$W0"; }

SUB="$WORK/sub"; new_repo "$SUB"; printf 's\n' > "$SUB/s.txt"; commit "$SUB"
R="$WORK/super"; new_repo "$R"; printf 'a\n' > "$R/a"; git -C "$R" -c protocol.file.allow=always submodule --quiet add "$SUB" sub; commit "$R"
git -C "$R" config -f .gitmodules submodule.sub.ignore all; git -C "$R" config diff.ignoreSubmodules all; commit "$R"
start; since; check "a clean submodule is not noted" quiet
printf 'x\n' >> "$R/sub/s.txt"; since; check "an edit in a submodule (GE2)" noted "1 submodule(s) have uncommitted changes"
check "reviewers read the note in the diff" contains "$D" "# Note: 1 submodule(s) have uncommitted changes"
start; since; check "an edit from before the start is not" quiet
printf 'y\n' >> "$R/sub/s.txt"; since; check "one more edit to the same file is" noted "1 submodule(s) have uncommitted"
start; printf 'S\n' > "$R/sub/.env"; since; check "so is a new secret in the submodule" noted "1 submodule(s) have uncommitted"
printf 'TOPSECRET\n' > "$R/sub/.env"
git -C "$R/sub" config user.email t@t; git -C "$R/sub" config user.name t; commit "$R/sub"; git -C "$R" config diff.submodule diff
since; check "a moved submodule (GE2)" noted "1 submodule(s) point to another commit"
check "it is in the diff although the config hides it" is "$(files "$P")" '["sub"]'
check "its secrets are not in the diff (GW1)" lacks "$D" TOPSECRET
check "its diff is the short form" contains "$D" "+Subproject commit"
git -C "$R" config --unset diff.ignoreSubmodules; git -C "$R" config -f .gitmodules submodule.sub.ignore none; since
check "nor when the config shows submodules (GW1)" lacks "$D" TOPSECRET

R="$WORK/tools"; new_repo "$R"; mkdir -p "$R/.claude/commands"; printf 'a\n' | tee "$R/a" "$R/.claude/old.md" > "$R/.claude/run.sh"; commit "$R"; printf 'mine\n' > "$R/.claude/mine.md"
start; since; check "a .claude/ file from before the start is not noted" quiet
for f in agent-reports explain-briefs; do mkdir -p "$R/.claude/$f"; printf 'r\n' > "$R/.claude/$f/r.md"; done
printf 'o\n' | tee "$R/.claude/orchestration.local.md" "$R/.claude/research-x-1.local.md" > "$R/.claude/deep-dive.local.md"
since; check "agent-flow's own files are not noted" quiet
printf 'x\n' > "$R/.claude/commands/x.md"; since; check "a new .claude/ file (GE3)" noted "1 new, changed or deleted file(s) under .claude/"
chmod +x "$R/.claude/run.sh"; rm "$R/.claude/old.md"; printf 'h\n' > "$R/.claude/hookify.x.local.md"; since; check "a mode change, a deletion, someone else's .local file" noted "4 new, changed or deleted"
git -C "$R" add -A; since; check "staging hides nothing" noted "4 new, changed or deleted"
commit "$R"; since; check "committing hides nothing" noted "4 new, changed or deleted"
check "committed .claude/ files stay out of the diff" is "$(files "$P")" '[]'

R="$WORK/flags"; new_repo "$R"; printf 'a\n' | tee "$R/a" "$R/b" "$R/c" > "$R/gone"; commit "$R"
git -C "$R" update-index --assume-unchanged a c; git -C "$R" update-index --skip-worktree b gone; rm "$R/gone"
start; since; check "flags without an edit are not noted" quiet
printf 'HIDDEN\n' | tee "$R/a" > "$R/b"; since; check "edits that git is told to ignore (GW13)" noted "2 edited file(s) are not reviewed"
check "they may be private, so they are not shown" lacks "$D" HIDDEN
LONG=$(printf '%0200d' 0); printf 'x\n' > "$WORK/blob"; BLOB=$(git -C "$R" hash-object -w "$WORK/blob")
for i in $(seq 1000 2000); do printf '100644 %s\tz/%s%s\n' "$BLOB" "$LONG" "$i"; done | git -C "$R" update-index --index-info
since; check "also in an index longer than a pipe holds" noted "2 edited file(s) are not reviewed"
git -C "$R" rm -rq --cached z; check "the flags stay" is "$(git -C "$R" ls-files -v | cut -c1 | tr -d '\n')" hShS

R="$WORK/attr"; new_repo "$R"; printf 'x\n' > "$R/a.js"; printf '\0\1' > "$R/p.png"; printf '*.js -diff\n' > "$R/.gitattributes"; commit "$R"
start; printf 'evil()\n' >> "$R/a.js"; printf '\0\2' > "$R/p.png"; mkdir "$R/dist"; printf 'o\n' > "$R/dist/o"; since
check "files without a text diff (GW8)" is "$(get "$P" unreadable)" '["dist/o","a.js","p.png"]'
check "reviewers see their names" contains "$D" "#   a.js (git shows no text diff)"
check "and the user a count" noted "content of 3 changed file(s)"
for i in $(seq 60); do printf '%s\n' "$i" > "$R/dist/$i"; done; since
check "at most 50 names" is "$(get "$P" unreadable | tr -cd ',' | wc -c | tr -d ' ')" 49
check "with the total in a note" noted "content of 63 changed file(s)"
check "which says that names are missing" noted "only the first 50 are named"

echo "Test 10: withheld secrets, counted since the start (GW2, GW3)"
R="$WORK/since"; new_repo "$R"; printf 'a\n' > "$R/a"; commit "$R"; start
check "nothing is withheld" is "$(get "$P" withheld_secrets)" 0
printf 'S\n' > "$R/.env"; count() { is "$(get "$P" withheld_secrets)" "$1"; }
since; check "a new one" count 1
probe --base "$T0"; check "also without --withheld-base" count 1
git -C "$R" add .env; since; check "staged" count 1
commit "$R"; since; check "committed" count 1
probe --base "$T0"; check "committed, without --withheld-base" count 1
check "the diff says so" contains "$D" "1 changed file(s) with secret-like names"
start; since; check "one from before the start" count 0
git -C "$R" rm -q --cached .env; git -C "$R" commit -qm rm; start; since; check "untracked since before the start" count 0
printf 'T\n' > "$R/.env"; since; check "edited since" count 1
rm "$R/.env"; since; check "deleted since" count 1
printf 'S\n' > "$R/.env"; since; check "put back" count 0
for f in .npmrc .pypirc .pgpass .git-credentials .htpasswd id_ecdsa id_dsa k.p8 k.ppk k.jks k.keystore secret.yaml prod-secrets.yaml credentials-prod.json terraform.tfvars Kubeconfig .env-prod .env_prod k.pem.bak service-account-prod.json; do
  printf 'S\n' > "$R/$f"
done
since; check "all secret-like names" count 20
check "none of them is shown" is "$(files "$P")" '[]'
# Files in directories that hold secrets; code in a module of that name stays reviewable.
R="$WORK/secret-dirs"; new_repo "$R"; printf 'a\n' > "$R/a"; commit "$R"; start
mkdir -p "$R/secrets" "$R/credentials" "$R/config/Secrets/deep" "$R/src/secrets"
HELD="secrets/.db_password secrets/db_password.txt credentials/gcp config/Secrets/deep/token secrets/api.yaml app.env.local env.production my-secret.yaml secret.txt local.settings.json"
for f in $HELD; do printf 'TOPSECRET\n' > "$R/$f"; done
printf 'code\n' > "$R/src/secrets/rotate.ts"; printf 'code\n' > "$R/src/environment.ts"
since; check "files in secret directories are withheld" count 10
check "their content is not in the diff" lacks "$D" TOPSECRET
check "source code there is reviewed" is "$(files "$P")" '["src/environment.ts","src/secrets/rotate.ts"]'
commit "$R"; start; for f in $HELD; do rm "$R/$f"; done; since
check "deleting them doesn't show their content" lacks "$D" TOPSECRET
# The names that the write guard protects, taken from its own list.
GUARD="$SCRIPT_DIR/../hooks/scripts/validate-changes.sh"
R="$WORK/guard"; new_repo "$R"
NAMES=$(sed -n '/^    \.env|/,/return 0/p' "$GUARD" | sed '/return/d; s/)$//' | tr -d ' \\\n' | tr '|*' '\nx')
check "the guard's list was read" test "$(wc -l <<< "$NAMES")" -ge 15
while IFS= read -r f; do printf 'S\n' > "$R/$f"; done <<< "$NAMES"
probe; check "the filter is as strict as the write guard" is "$(files "$P")" '[]'

echo "Test 11: default base (GW14)"
R="$WORK/master"; new_repo "$R"; printf 'a\n' > "$R/a"; commit "$R"
probe; check "measured from HEAD: noted" noted "measured from HEAD"
git -C "$R" update-ref refs/remotes/origin/master main; git -C "$R" checkout -qb topic; printf 'c\n' > "$R/c"; commit "$R"
probe; check "origin/master is found" is "$(files "$P")" '["c"]'; check "without a note" quiet
git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/gone
probe; check "also when origin/HEAD points nowhere" is "$(files "$P")" '["c"]'

echo "Test 11b: every line shows its number in the new file"
R="$WORK/numbers"; new_repo "$R"; seq 30 > "$R/a"; printf 'one' > "$R/b"; commit "$R"
{ echo top; seq 14; echo '@@ -1 +1 @@'; echo '+++ x'; seq 17 30; echo '-- end'; } > "$R/a"; printf 'one\ntwo' > "$R/b"; printf 'first\n\nthird\n' > "$R/c"
probe
WRONG=0; SEEN=0
for f in a b c; do
  while IFS= read -r line; do  # "    12 +text": the text must be line 12 of the file
    read -r n _ <<< "$line"; text=$(sed -E 's/^ *[0-9]+ [+ ]//' <<< "$line"); SEEN=$((SEEN + 1))
    [[ "$(sed -n "${n}p" "$R/$f")" == "$text" ]] || { WRONG=$((WRONG + 1)); echo "    $f: $line"; }
  done < <(awk -v f="+++ b/$f" '$0 == f { on = 1; next } /^diff --git/ { on = 0 } on' "$D" | grep -E '^ *[0-9]+ [+ ]')
done
check "the numbers are those of the file, also next to text that looks like a header" is "$WRONG" 0
check "all lines of the three files that the diff shows were compared" is "$((SEEN > 20))" 1
check "a removed line has none" contains "$D" "       -15"

echo "Test 12: ids at both ends of every diff (GW15)"
since() { probe --base "$T0" --withheld-base "$W0" --fix-base "$1"; }
start; printf 'd\n' > "$R/d"; printf 'no newline' > "$R/e"; probe --base "$T0"; T1=$(get "$P" tree); printf 'f\n' > "$R/f"; since "$T1"
check "end_id is the last line" is "$(tail -1 "$D")" "# end_id: $(get "$P" end_id)"
check "the fix diff has its own" is "$(tail -1 "$(get "$P" fix_diff_path)")" "# end_id: $(get "$P" fix_end_id)"
check "all four ids differ" is "$(printf '%s\n' "$(get "$P" scope_id)" "$(get "$P" end_id)" "$(get "$P" fix_scope_id)" "$(get "$P" fix_end_id)" | grep -E '^[0-9a-f]{40,64}$' | sort -u | wc -l | tr -d ' ')" 4
P=$(bash "$PROBE" --workdir "$WORK/plain")
check "outside git they are empty" is "$(get "$P" end_id)$(get "$P" fix_end_id)$(get "$P" withheld_id)$(get "$P" unreadable)" "[]"

echo "Test 13: hostile and unusual settings"
R="$WORK/hostile"; new_repo "$R"; seq 40 | sed 's/^20$//' > "$R/a.txt"; printf 'q\n' > "$R/b.txt"; printf '*.txt diff=x\n' > "$R/.gitattributes"; commit "$R"
start; sed 's/^2[15]$/X/' "$R/a.txt" > "$WORK/a"; cp "$WORK/a" "$R/a.txt"; printf 'r\r\nCRLF\r\n' > "$R/b.txt"
probe --base "$T0"; cp "$D" "$WORK/plain.diff"
printf 'b.txt\na.txt\n' > "$WORK/order"; printf '#!/bin/sh\ntouch %s\n' "$WORK/hooked" | tee "$R/.git/hooks/post-index-change" > "$WORK/evil"; chmod +x "$R/.git/hooks/post-index-change" "$WORK/evil"
while read -r key value; do git -C "$R" config "$key" "$value"; done <<CONFIG
diff.context 0
diff.interHunkContext 9
diff.orderFile $WORK/order
diff.algorithm patience
diff.mnemonicPrefix true
diff.relative true
diff.renames false
diff.suppressBlankEmpty true
diff.x.textconv $WORK/evil
diff.x.command $WORK/evil
core.safecrlf true
core.fsmonitor $WORK/evil
core.splitIndex true
CONFIG
INDEX_BEFORE=$(git hash-object "$R/.git/index"); CONFIG_BEFORE=$(git hash-object "$R/.git/config")
P=$(GIT_DIFF_OPTS=-u0 GIT_EXTERNAL_DIFF="$WORK/evil" GIT_OBJECT_DIRECTORY="$WORK/nowhere" bash "$PROBE" --workdir "$R" --base "$T0"); D=$(get "$P" diff_path)
check "the diff is the same (GI4, GW12)" cmp "$WORK/plain.diff" "$D"
check "no command from the config ran" test ! -e "$WORK/hooked"
check "index and config are unchanged" is "$(git hash-object "$R/.git/index") $(git hash-object "$R/.git/config") $(find "$R/.git" -name 'sharedindex.*')" "$INDEX_BEFORE $CONFIG_BEFORE "
R="$WORK/crlf"; new_repo "$R"; printf 'a\n' > "$R/a"; commit "$R"; git -C "$R" config core.autocrlf input; git -C "$R" config core.safecrlf true; printf 'a\r\nb\r\n' > "$R/a"
probe; check "core.safecrlf doesn't stop the snapshot (GW12)" contains "$D" "+b"
R="$WORK/dirfile"; new_repo "$R"; mkdir "$R/d"; printf 'a\n' > "$R/d/f"; commit "$R"; rm -r "$R/d"; printf 'b\n' > "$R/d"
probe; check "a directory replaced by a file" is "$(files "$P")" '["d","d/f"]'
R="$WORK/rename"; new_repo "$R"; seq 30000 > "$R/big.txt"; commit "$R"; git -C "$R" mv big.txt moved.txt; probe
check "a large rename stays a rename (GI2)" contains "$D" "rename to moved.txt"
check "and shows no deleted lines" lacks "$D" "-12345"
check "both names are among the reviewed files" is "$(tr '\n' ' ' < "$(get "$P" files_path)")" "big.txt moved.txt "
git -C "$R" reset -q --hard; printf 'shown\n' > "$R/new.txt"; printf 'other\n' > "$WORK/blob"
git -C "$R" replace "$(git -C "$R" hash-object -w new.txt)" "$(git -C "$R" hash-object -w "$WORK/blob")"; probe
check "replaced objects are shown as they are" contains "$D" "+shown"
mkdir "$WORK/bin"; printf '#!/bin/sh\nfor f; do :; done\ncat "$f"\nexit 1\n' > "$WORK/bin/iconv"
printf '#!/bin/sh\nfor f; do case "$f" in *rev-parse*) echo "fatal: detected dubious ownership in repository" >&2; exit 128;; esac; done\n' > "$WORK/bin/git"
chmod +x "$WORK/bin/iconv"
check "an iconv that exits 1 doesn't double the JSON" is "$(get "$(PATH="$WORK/bin:$PATH" bash "$PROBE" --workdir "$R")" git)" true
chmod +x "$WORK/bin/git"
(PATH="$WORK/bin:$PATH"; fails_with "dubious ownership" --workdir "$R") && ok "a repository that git refuses is an error, not 'no repository'" || bad "a repository that git refuses is an error, not 'no repository'"
R="$WORK/worktrees"; new_repo "$R"; printf 'a\n' > "$R/a"; commit "$R"; new_repo "$R/.claude/worktrees/w"; printf 'w\n' > "$R/.claude/worktrees/w/f"
W0=$(get "$(bash "$PROBE" --workdir "$R")" withheld_id)
check "a repository under .claude/ has a stable id" is "$(get "$(bash "$PROBE" --workdir "$R")" withheld_id)" "$W0"
printf 'edit\n' > "$R/.claude/worktrees/w/f"; probe --withheld-base "$W0"
check "an edit in it is noted" is "$(get "$P" notes | grep -c '1 new, changed or deleted file(s) under .claude/')" 1

echo "Test 14: the output directory (GW6, GI5)"
R="$WORK/link"; new_repo "$R"; printf 'a\n' > "$R/a"; commit "$R"; mkdir "$WORK/outside"
ln -s "$WORK/outside" "$R/.claude"; check "a symlinked .claude is refused" fails_with "goes through a symlink" --workdir "$R"
rm "$R/.claude"; mkdir "$R/.claude"; ln -s "$WORK/outside" "$R/.claude/agent-flow-diff"; check "so is a symlinked output directory" fails_with "goes through a symlink" --workdir "$R"
check "nothing was written outside" is "$(ls -A "$WORK/outside")" ""
rm "$R/.claude/agent-flow-diff"; mkdir "$R/.claude/agent-flow-diff"; printf 'keep\n' > "$WORK/victim"; ln -s "$WORK/victim" "$R/.claude/agent-flow-diff/.gitignore"
printf 'b\n' > "$R/a"; probe; rm "$D"; ln -s "$WORK/victim" "$D"; probe
check "a planted link is replaced, not followed" is "$(cat "$WORK/victim")" keep
check "git ignores the directory" is "$(git -C "$R" status --porcelain)" " M a"
check "the diff is private" is "$(ls -l "$D" | cut -c1-10)" "-rw-------"
check "bad withheld base" fails_with "no such blob" --workdir "$R" --withheld-base 1234567

echo "============================================"
if [[ "$FAILED" -eq 0 ]]; then echo "✓ All tests passed"; else echo "✗ Failed tests: $FAILED"; exit 1; fi
