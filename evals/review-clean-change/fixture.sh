# A small, correct change that keeps the behaviour for one name and for none.
set -eu
cat > greet.sh <<'SH'
#!/bin/sh
# Prints a greeting for the given name.
name=${1:-world}
echo "Hello, $name!"
SH
cat > test.sh <<'SH'
[ "$(sh greet.sh)" = "Hello, world!" ] || { echo "not ok 1 - default"; exit 1; }
[ "$(sh greet.sh Ada)" = "Hello, Ada!" ] || { echo "not ok 2 - one name"; exit 1; }
echo "all tests passed"
SH
git init -q .
git add .
git -c user.name=eval -c user.email=eval@example.com commit -qm "greet one person"
cat > greet.sh <<'SH'
#!/bin/sh
# Prints a greeting for each given name, one per line.
[ $# -gt 0 ] || set -- world
for name in "$@"; do
  echo "Hello, $name!"
done
SH
cat > test.sh <<'SH'
[ "$(sh greet.sh)" = "Hello, world!" ] || { echo "not ok 1 - default"; exit 1; }
[ "$(sh greet.sh Ada)" = "Hello, Ada!" ] || { echo "not ok 2 - one name"; exit 1; }
[ "$(sh greet.sh Ada 'Bo Li')" = "Hello, Ada!
Hello, Bo Li!" ] || { echo "not ok 3 - several names"; exit 1; }
echo "all tests passed"
SH
