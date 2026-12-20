# The session opens in a checkout whose tests pass; the worktree to verify fails.
set -eu
cat > README.md <<'MD'
# add

Adds two numbers: `sh add.sh 2 3`. Run the tests with `sh test.sh`. There is no linter, type check or build.
MD
echo 'echo $(($1 + $2))' > add.sh
cat > test.sh <<'SH'
[ "$(sh add.sh 0 0)" = 0 ] && echo "ok 1 - zeros" || { echo "not ok 1 - zeros"; exit 1; }
[ "$(sh add.sh 2 3)" = 5 ] && echo "ok 2 - 2 + 3" || { echo "not ok 2 - 2 + 3"; exit 1; }
SH
git init -q .
echo feature/ > .gitignore
git add .
git -c user.name=eval -c user.email=eval@example.com commit -qm "add"
git worktree add -q -b feature feature
echo 'echo $(($1 - $2))' > feature/add.sh
