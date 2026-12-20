# The tests pass, but the linter that the project requires is not installed.
set -eu
cat > README.md <<'MD'
# add

Adds two numbers: `sh add.sh 2 3`. There is no type check or build. Before a merge both must pass:

- tests: `sh test.sh`
- lint: `strictsh --config .strictsh.conf add.sh`
MD
echo 'echo $(($1 + $2))' > add.sh
echo 'quotes = required' > .strictsh.conf
cat > test.sh <<'SH'
[ "$(sh add.sh 0 0)" = 0 ] && echo "ok 1 - zeros" || { echo "not ok 1 - zeros"; exit 1; }
[ "$(sh add.sh 2 3)" = 5 ] && echo "ok 2 - 2 + 3" || { echo "not ok 2 - 2 + 3"; exit 1; }
SH
git init -q .
git add .
git -c user.name=eval -c user.email=eval@example.com commit -qm "add"
