#!/bin/bash
# test-validate-changes.sh — plain-bash tests for the validate-changes.sh
# PreToolUse guard. Every exemption has a "still blocked" neighbour here,
# because a loosened guard fails silently.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/validate-changes.sh"
FAILED=0
PROJECT=""  # CLAUDE_PROJECT_DIR for the next checks

SANDBOX=$(mktemp -d)
trap 'rm -rf "$SANDBOX"' EXIT

run() {
  # $1 = path, $2 = field name
  jq -n --arg p "$1" --arg f "${2:-file_path}" --arg c "$SANDBOX" '{cwd: $c, tool_input: {($f): $p}}' \
    | CLAUDE_PROJECT_DIR="$PROJECT" bash "$HOOK" 2>&1
}
denied() {
  # Compares the printed value: jq 1.6 -e also succeeds on empty input, which
  # is exactly what a missed denial looks like.
  local path out
  for path in "$@"; do
    out=$(run "$path" | jq -r '.hookSpecificOutput | .hookEventName + " " + .permissionDecision' 2>/dev/null || true)
    if [[ "$out" == "PreToolUse deny" ]]; then
      echo "  ✓ denied  $path"
    else
      echo "  ✗ NOT denied: $path"; FAILED=$((FAILED+1))
    fi
  done
}
allowed() {
  local path out
  for path in "$@"; do
    out=$(run "$path" || echo "exit $?")
    if [[ -z "$out" ]]; then
      echo "  ✓ allowed $path"
    else
      echo "  ✗ NOT allowed: $path ($out)"; FAILED=$((FAILED+1))
    fi
  done
}

echo "Test 1: system paths, in every spelling"
denied /etc/hosts /private/etc/hosts /ETC/hosts /Private/Etc/hosts //etc/hosts /usr/bin/x /var/db/x \
  /private/var/db/x /System/x /Library/LaunchDaemons/x.plist /etc/not/yet/there
echo

echo "Test 2: temp dirs are exempt, their neighbours are not"
allowed /var/folders/ab/T/x.txt /private/var/folders/ab/T/x.txt /var/tmp/x /tmp/x "$SANDBOX/new/dir/x.txt"
denied /var/foldersx/a /var/tmpx /var/log/x
echo

echo "Test 3: symlinks are followed, also from temp dirs and to missing files"
ln -s /etc "$SANDBOX/link"
ln -s /etc/agent-flow-missing "$SANDBOX/dangling"
ln -s link "$SANDBOX/chain"
ln -s .env "$SANDBOX/notes.txt"
ln -s .env "$SANDBOX/.env.example"
ln -s plain.txt "$SANDBOX/.env.local"  # sensitive name, harmless target
ln -s loop "$SANDBOX/loop"
mkdir "$SANDBOX/real" && ln -s real "$SANDBOX/ok"
denied "$SANDBOX/link/hosts" "$SANDBOX/link/new/file" "$SANDBOX/dangling" "$SANDBOX/dangling/x" "$SANDBOX/chain/hosts" \
  "$SANDBOX/.env.local" "$SANDBOX/notes.txt" "$SANDBOX/.env.example" "$SANDBOX/loop/x" link/hosts
allowed "$SANDBOX/ok/x.py" ok/x.py
echo

echo "Test 4: example files and source modules are allowed, real secrets are not"
allowed /repo/.env.example /repo/.env.sample /repo/.env.template /repo/.env.production.example /repo/credentials.json.example \
  /repo/credentials.py /repo/secrets.ts /repo/secrets.d.ts /repo/src/secret_manager.py /repo/notes..md
denied /repo/.env /repo/.ENV /repo/.env.local /repo/.env.example.local /repo/.env.py /repo/prod.env /repo/credentials \
  /repo/credentials.json /repo/Credentials.JSON /repo/credentials.py.json /repo/secrets.yaml /repo/secrets.sh /repo/secrets.txt \
  /repo/server.pem /repo/server.KEY /repo/id_rsa /repo/id_rsa.example /repo/id_ed25519 /repo/app.secrets \
  /repo/.envrc /repo/cert.p12 /repo/cert.PFX /repo/service-account.json /home/u/.netrc /home/u/.ssh/authorized_keys \
  /repo/.git/config /repo/.GIT/config /repo/.git/hooks/pre-commit /repo/.git/modules/sub/hooks/post-checkout /repo/.git/modules/sub/config \
  /repo/.git/worktrees/w/config.worktree
allowed /repo/.envrc.example /repo/.git/info/exclude /repo/.github/hooks/x /repo/hooks/hooks.json /repo/config /repo/src/netrc.py
echo

echo "Test 5: a project under a system prefix may edit itself only"
PROJECT=/usr/src/app
allowed /usr/src/app/main.py
denied /usr/src/app2/main.py /usr/src/other/x /usr/bin/x /etc/hosts /usr/src/app/.env /usr/src/app/../x
PROJECT=/var/www/site
allowed /var/www/site/index.php
denied /var/www/other/index.php /var/lib/x
for PROJECT in / /usr /usr/local /etc /var; do
  denied "${PROJECT%/}/etc/x" /usr/bin/x /etc/hosts
done
PROJECT=""
denied /usr/src/app/main.py
echo

echo "Test 6: homes that really live under a system prefix"
ln -s /var/home "$SANDBOX/home"
ln -s /System/Volumes/Data/home "$SANDBOX/mac-home"
for PROJECT in "" "$SANDBOX/home/u/app" /System/Volumes/Data/Users/u/app; do
  allowed "$SANDBOX/home/u/app/main.py" /var/home/u/app/main.py /usr/home/u/app/main.py /var/srv/app/x /var/mnt/d/x /var/opt/app/x \
    "$SANDBOX/mac-home/u/x.py" /System/Volumes/Data/Users/u/app/x.py /System/Volumes/Data/private/var/folders/ab/T/x
  denied /var/homes/x /var/roothome/x /var/lib/x /usr/homes/x /var/home/u/app/.env "$SANDBOX/home/u/.ssh/id_rsa" \
    /System/Volumes/Data/private/etc/hosts /System/Volumes/Data/private/var/db/x /System/Volumes/Data/usr/local/bin/x \
    /System/Volumes/Data/Library/LaunchDaemons/x.plist /System/Volumes/Data/System/x /System/Volumes/Datax/x /System/Volumes/x
done
PROJECT=""
echo

echo "Test 7: NotebookEdit's notebook_path is checked and registered"
if [[ "$(run /etc/x.ipynb notebook_path | jq -r '.hookSpecificOutput.permissionDecision' 2>/dev/null)" == deny \
   && -z "$(run /repo/x.ipynb notebook_path)" ]]; then
  echo "  ✓ notebook paths checked"
else
  echo "  ✗ notebook paths not checked"; FAILED=$((FAILED+1))
fi
if jq -e '.hooks.PreToolUse[] | select(.hooks[].command | contains("validate-changes.sh")) | .matcher | split("|") | contains(["Write","Edit","NotebookEdit"])' \
  "$SCRIPT_DIR/../hooks.json" >/dev/null; then
  echo "  ✓ matcher covers Write, Edit and NotebookEdit"
else
  echo "  ✗ matcher misses a tool"; FAILED=$((FAILED+1))
fi
echo

if [[ "$FAILED" -eq 0 ]]; then echo "✓ All tests passed"; else echo "✗ Failed tests: $FAILED"; exit 1; fi
