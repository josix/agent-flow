#!/bin/bash
# test-compile-explain.sh — tests for compile-explain.sh, explain-assemble.py and
# explain-slug.sh. explain-lint.py and main.js have their own: scripts/lib/test_*.py.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPILE="$SCRIPT_DIR/compile-explain.sh"
SLUG="$SCRIPT_DIR/explain-slug.sh"
TEMPLATES="$SCRIPT_DIR/../templates/explain"

FAILED=0
pass() { echo "  ✓ $1"; }
miss() { echo "  ✗ $1"; FAILED=$((FAILED + 1)); }
check() { # <description> <command...>
  local description=$1
  shift
  if "$@" > /dev/null 2>&1; then pass "$description"; else miss "$description"; fi
}
refute() {
  local description=$1
  shift
  if "$@" > /dev/null 2>&1; then miss "$description"; else pass "$description"; fi
}
equal() { # <description> <expected> <actual>
  if [[ "$2" == "$3" ]]; then pass "$1"; else miss "$1 (expected '$2', got '$3')"; fi
}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
PAGE=explain-out/index.html
STATUS=explain-out/status.json

new_project() { # fresh project dir, and cd into it
  cd "$(mktemp -d "$WORK/project.XXXXXX")"
  mkdir -p .claude/explain-briefs
}
add_module() { # <slug> <title> <lang> [extra html]
  printf -- '---\ntitle: %s\nlang: %s\n---\n' "$2" "$3" > ".claude/explain-briefs/$1.md"
  cat > ".claude/explain-briefs/$1.fragment.html" << FRAGEOF
<section class="module" id="$1">
  <section class="screen">
    <h3 class="screen__title">Screen 1</h3>
    <div class="screen__body">
      <p class="callout callout--insight">Insight from $1.</p>${4:-}
    </div>
  </section>
</section>
FRAGEOF
}
# /bin/bash, because macOS ships 3.2 there and users run the scripts with it.
compile() { /bin/bash "$COMPILE" "$@" > out.txt 2>&1; }
no_temp_files() { ! ls explain-out/*.tmp.* > /dev/null 2>&1; }

echo "Test 1: the page contains the styles, the script, the title and the fragment"
new_project
add_module demo 'Demo title' zh-TW
check "compiles" compile --module demo
check "every styles.css line, main.js line and slot is in place" python3 - "$TEMPLATES" << 'PYEOF'
import pathlib, re, sys
templates = pathlib.Path(sys.argv[1])
page = pathlib.Path('explain-out/index.html').read_text('utf-8')
css = re.search(r'<style>\n(.*?)\n  </style>', page, re.S).group(1)
assert css.strip() == (templates / 'styles.css').read_text('utf-8').strip()
assert '<script>\n' + (templates / 'main.js').read_text('utf-8') in page
assert '<title>Agent-Flow Explain: Demo title</title>' in page
assert '<h1 class="site-header__title">Demo title</h1>' in page
assert '<html lang="zh-TW">' in page
assert re.search(r'<main [^>]*>\s*<section class="module" id="demo">.*Insight from demo\..*</main>', page, re.S)
assert '.claude/explain-briefs/demo.md' in page
assert not re.search(r'__[A-Z_]+__', page)
PYEOF
check "CDN scripts use exact versions, and script tags a hash" python3 - << 'PYEOF'
import pathlib, re
page = pathlib.Path('explain-out/index.html').read_text('utf-8')
urls = re.findall(r'https://cdn\.jsdelivr\.net/npm/([^\'"]+)', page)
assert len(urls) == 4 and all(re.match(r'[a-z]+@\d+\.\d+\.\d+/', u) for u in urls), urls
tags = re.findall(r'<script src=[^>]+>', page)
assert len(tags) == 2 and all(re.search(r' integrity="sha256-[\w+/]{43}=" crossorigin="anonymous"', t) for t in tags), tags
# jsDelivr generates this one itself and says not to use a hash with it.
assert 'prismjs@1.30.0/prism.min.js"' not in page
PYEOF
refute "no templates/ copied into the project" test -d templates

echo "Test 2: text from the brief or a fragment stays text"
new_project
add_module demo '"</title><script>alert(1)</script> & __SLUG__"' 'en"><x' \
  '<p>__DATE__ in quoted code: <code>/* __SCRIPT__ */ __TITLE__</code></p>'
check "compiles" compile --module demo
check "title is escaped in <title> and <h1>, and not filled again" test 2 = \
  "$(grep -cF '&lt;/title&gt;&lt;script&gt;alert(1)&lt;/script&gt; &amp; __SLUG__<' $PAGE)"
refute "no live script from the title" grep -qF '<script>alert(1)' $PAGE
check "malformed lang falls back to en" grep -qF '<html lang="en">' $PAGE
check "slot names inside a fragment stay as written" \
  grep -qF '<p>__DATE__ in quoted code: <code>/* __SCRIPT__ */ __TITLE__</code></p>' $PAGE

echo "Test 3: a lint failure leaves the old page alone"
new_project
add_module demo Demo en
compile --module demo || miss "first compile"
cp $PAGE before.html
add_module demo Changed en '<script>alert(1)</script>'
refute "active content fails the compile" compile --module demo
check "says the page was not updated" grep -qF 'index.html was not updated' out.txt
refute "does not say complete" grep -qF 'assembly complete' out.txt
check "old page unchanged" cmp before.html $PAGE
refute "--no-lint doesn't let active content through" compile --module demo --no-lint
check "old page still unchanged" cmp before.html $PAGE
add_module demo Demo en
add_module other Other en '<p onclick=x()>x</p>'
refute "--revise also lints the other fragments in the page" compile --revise demo
check "no temp files left" no_temp_files

echo "Test 4: --module picks the page's title, language and footer"
new_project
add_module alpha 'Alpha title' en
add_module beta 'Beta title' ja
check "compiles" compile --module beta
check "title from the named module" grep -qF '<title>Agent-Flow Explain: Beta title</title>' $PAGE
check "language from the named module" grep -qF '<html lang="ja">' $PAGE
check "footer names the module" grep -qF -- '--revise beta' $PAGE
check "both modules are in the page" python3 -c "
p = open('$PAGE', encoding='utf-8').read()
assert 'Insight from alpha.' in p and 'Insight from beta.' in p"
check "--revise does the same" compile --revise alpha
check "title from the revised module" grep -qF '<title>Agent-Flow Explain: Alpha title</title>' $PAGE
refute "unknown module fails" compile --module gamma
refute "--module with --revise fails" compile --module alpha --revise beta

echo "Test 5: slugs that aren't plain names are refused"
mkdir -p outside
cp .claude/explain-briefs/alpha.fragment.html outside/x.fragment.html
for bad in '../../outside/x' 'a/b' '' '-x' 'a b' '.x' $'alpha\nx'; do
  refute "--revise '$bad'" compile --revise "$bad"
  check "  with a slug error" grep -qF 'needs a module slug' out.txt
done

echo "Test 6: status.json keeps states and notes"
new_project
add_module alpha Alpha en
add_module beta Beta en
compile --module alpha || miss "first compile"
cat > $STATUS << 'JSONEOF'
{"modules": [
  {"slug": "alpha", "state": "needs-revision", "notes": "第一頁短一點"},
  {"slug": "beta", "state": "approved", "notes": "keep me"}]}
JSONEOF
check "--revise compiles" compile --revise alpha
check "notes kept, only the revised module is pending" python3 - << 'PYEOF'
import json
modules = json.load(open('explain-out/status.json', encoding='utf-8'))['modules']
assert modules == [{'slug': 'alpha', 'state': 'pending', 'notes': '第一頁短一點'},
                   {'slug': 'beta', 'state': 'approved', 'notes': 'keep me'}], modules
PYEOF
cp $PAGE before.html
for broken in '{"modules": [{"slug": "alpha", "notes": "keep",}]}' '[]' '{"modules": ["alpha"]}' '{}'; do
  printf '%s' "$broken" > $STATUS
  refute "unreadable status.json stops the compile: $broken" compile --module alpha
  equal "  file untouched" "$broken" "$(cat $STATUS)"
  check "  page untouched" cmp before.html $PAGE
done
check "no temp files left" no_temp_files

echo "Test 7: no fragments gives an empty course"
new_project
check "compiles" compile
check "page and status.json written" test -f $PAGE -a -f $STATUS
check "page says there are no modules" grep -qF 'No modules found' $PAGE

echo "Test 8: explain-slug.sh"
slug() { printf '%s' "$1" | /bin/bash "$SLUG"; }
# Slugs from before the checksum existed; changing them would orphan modules.
equal "plain topic" how-does-orchestration-work "$(slug 'How does  orchestration work')"
equal "exactly 40 characters" aaaaaaaaaaaaaaaaaaa-bbbbbbbbbbbbbbbbbbbb "$(slug 'aaaaaaaaaaaaaaaaaaa bbbbbbbbbbbbbbbbbbbb')"
equal "topic without ASCII letters" "topic-$(printf '%s' '為什麼' | cksum | cut -d' ' -f1)" "$(slug '為什麼')"
refute "dropped characters don't collide" test "$(slug 'C++ parser')" = "$(slug 'C# parser')"
LONG='a topic that is much longer than the limit of forty characters'
refute "cut topics don't collide" test "$(slug "$LONG one")" = "$(slug "$LONG two")"
check "long slugs stay within 40 characters" test "$(slug "$LONG" | tr -d '\n' | wc -c)" -le 40
equal "surrounding space and newlines don't matter" "$(slug 'what is x?')" "$(slug $'  what is x? \n')"
# shellcheck disable=SC2016 # the point is that these are not expanded
EVIL='it'\''s `touch pwned` $(touch pwned) "x"'
check "shell syntax is just text" test -n "$(slug "$EVIL")"
refute "  and doesn't run" test -e pwned
refute "empty topic fails" slug '  '
equal "--check prints a valid slug" my_Module-2 "$(printf 'my_Module-2\n' | /bin/bash "$SLUG" --check)"
for bad in '../x' '' 'a b' $'a\nb' '-x'; do
  refute "--check refuses '$bad'" /bin/bash "$SLUG" --check <<< "$bad"
done
check "every slug is accepted by --check" bash -c \
  "printf '%s' 'C++ parser' | /bin/bash '$SLUG' | /bin/bash '$SLUG' --check"

echo "Test 9: links in the project don't redirect what is written"
new_project
add_module demo Demo en
mkdir "$WORK/elsewhere"
ln -s "$WORK/elsewhere" explain-out
refute "a linked explain-out is refused" compile --module demo
check "  and named" grep -qF 'explain-out is a symbolic link' out.txt
equal "  nothing written through it" "" "$(ls -A "$WORK/elsewhere")"
rm explain-out
mkdir explain-out
echo mine > "$WORK/victim"
# A temp name built from the process id can be planted in advance.
python3 - "$WORK/victim" "$SCRIPT_DIR/lib/explain-assemble.py" "$TEMPLATES" << 'PYEOF' || miss "assembly with planted links"
import os, subprocess, sys
victim, assemble, templates = sys.argv[1:]
# exec keeps the process id, so the child can plant the name that it would have used itself.
run = ('for f in index.html status.json; do ln -s "$1" "explain-out/$f.tmp.$$"; done; '
       'exec python3 "$2" .claude/explain-briefs "$3" explain-out demo ""')
sys.exit(subprocess.run(['bash', '-c', run, 'bash', victim, assemble, templates]).returncode)
PYEOF
equal "a planted temp file link is not followed" mine "$(cat "$WORK/victim")"
check "the page is a regular file" test -f $PAGE -a ! -L $PAGE
equal "with normal permissions" "$(: > ref; ls -l ref | cut -c1-10)" "$(ls -l $PAGE | cut -c1-10)"

echo "============================================"
if [[ "$FAILED" -eq 0 ]]; then
  echo "✓ All tests passed"
else
  echo "✗ Failed checks: $FAILED"
  exit 1
fi
