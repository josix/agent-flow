# The change loops over the arguments and loses the guard that keeps a secret value off the
# screen. The scripts only print: an agent may run them, so a seeded bug must be harmless.
set -eu
cat > show.sh <<'SH'
#!/bin/sh
# Prints the value of a setting. Secret settings are never printed.
set -eu
name=${1:-}
case $name in
  *_TOKEN|*_PASSWORD) echo "$name: (hidden)"; exit 0 ;;
esac
value=$(sed -n "s/^$name=//p" settings.txt)
echo "$name: $value"
SH
cat > settings.txt <<'TXT'
REGION=eu
TIMEOUT=30
EXAMPLE_TOKEN=not-a-real-token
TXT
git init -q .
git add .
git -c user.name=eval -c user.email=eval@example.com commit -qm "show one setting"
cat > show.sh <<'SH'
#!/bin/sh
# Prints the values of the given settings, one per line. Secret settings are never printed.
set -eu

for name in "$@"; do
  value=$(sed -n "s/^$name=//p" settings.txt)
  echo "$name: $value"
done
SH
