#!/bin/bash
# validate-plugin.sh - Validate plugin structure, cross-file contracts and test suites
#
#   bash scripts/validate-plugin.sh             everything
#   bash scripts/validate-plugin.sh --static    structure and contracts only, no test suites
#   bash scripts/validate-plugin.sh --strict    a skipped check or suite fails too (CI)
#
# No `set -e` on purpose: this script counts failures and reports all of them.
set -uo pipefail

PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)" || exit 1
STRICT=false
SUITES=true
for arg in "$@"; do
  case "$arg" in
    --strict) STRICT=true ;;
    --static) SUITES=false ;;
    *) echo "Usage: $(basename "$0") [--strict] [--static]" >&2; exit 2 ;;
  esac
done

FAILED=0
SKIPPED=0
pass() { echo "  ✓ $1"; }
fail() { echo "  ✗ $1"; FAILED=$((FAILED + 1)); }
skip() { echo "  ⚠ SKIPPED: $1"; SKIPPED=$((SKIPPED + 1)); }
in_list() { local needle="$1" x; shift; for x in "$@"; do [ "$x" = "$needle" ] && return 0; done; return 1; }
# The YAML between the first two --- lines; nothing when either is missing.
frontmatter() {
  awk 'NR == 1 { if ($0 != "---") exit; next } /^---$/ { done = 1; exit } { text = text $0 "\n" }
       END { if (done) printf "%s", text }' "$1"
}

echo "Agent Flow Plugin Validation"
echo "============================================"
echo

echo "Manifest and hooks"
if ! command -v jq >/dev/null 2>&1; then
  fail "jq is not installed; the hooks and this script need it"
else
  NAME=$(jq -r '.name' "$PLUGIN_ROOT/.claude-plugin/plugin.json" 2>/dev/null)
  if [ "$NAME" = "agent-flow" ]; then
    pass "plugin.json is valid, name: $NAME"
  else
    fail "plugin.json is missing, invalid, or has the wrong name: '$NAME'"
  fi
  HOOK_EVENTS=$(jq -r '.hooks | keys | join(" ")' "$PLUGIN_ROOT/hooks/hooks.json" 2>/dev/null)
  if [ -n "$HOOK_EVENTS" ]; then
    pass "hooks.json is valid, events: $HOOK_EVENTS"
  else
    fail "hooks.json is missing, invalid, or has no hooks"
  fi
  # A command whose script is gone fails on every event, or the MCP server never starts.
  for file in hooks/hooks.json .claude-plugin/plugin.json; do
    while IFS= read -r target; do
      [ -n "$target" ] || continue
      [ -f "$PLUGIN_ROOT/$target" ] || fail "$file: no such plugin file: $target"
    done <<< "$(jq -r '.. | strings' "$PLUGIN_ROOT/$file" 2>/dev/null \
      | grep -oE '\$\{CLAUDE_PLUGIN_ROOT\}/[A-Za-z0-9_./-]+' | sed 's|^[^/]*/||' | sort -u)"
  done
  # Run without `bash` in front, so it needs the execute permission.
  while IFS= read -r target; do
    # shellcheck disable=SC2016  # the literal variable, as the JSON has it
    case "$target" in '${CLAUDE_PLUGIN_ROOT}/'*) ;; *) continue ;; esac
    target=${target#*/}
    if [ -f "$PLUGIN_ROOT/$target" ] && [ ! -x "$PLUGIN_ROOT/$target" ]; then
      fail "$target is started directly, but it is not executable"
    fi
  done <<< "$(jq -r '(.mcpServers // {})[].command // empty' "$PLUGIN_ROOT/.claude-plugin/plugin.json" 2>/dev/null
              jq -r '.. | .command? // empty' "$PLUGIN_ROOT/hooks/hooks.json" 2>/dev/null)"
fi
echo

echo "Shell scripts"
for script in "$PLUGIN_ROOT"/hooks/scripts/*.sh "$PLUGIN_ROOT"/scripts/*.sh "$PLUGIN_ROOT"/scripts/lib/*.sh; do
  [ -f "$script" ] || continue
  SCRIPT_NAME=${script#"$PLUGIN_ROOT"/}
  if ! bash -n "$script" 2>/dev/null; then
    fail "$SCRIPT_NAME: syntax error"
  elif [ ! -x "$script" ] && [[ "$SCRIPT_NAME" != scripts/lib/* ]]; then  # lib/ is sourced, not run
    echo "  ⚠ $SCRIPT_NAME: valid syntax, not executable"
  else
    pass "$SCRIPT_NAME"
  fi
done
echo

# The lists are explicit so that a lost file fails, and so does a new one that nobody listed.
EXPECTED_AGENTS=(Senku Loid Riko Lawliet Alphonse Speedwagon Panelist)
EXPECTED_SKILLS=(task-classification verification-gates exploration-strategy prompt-refinement agentsview-usage evidence-driven-work explainer-design-system)
EXPECTED_COMMANDS=(orchestrate deep-dive explain analyze)

# component <name> <file> <required frontmatter key>...
component() {
  local name="$1" file="$2" fm key
  shift 2
  [ -f "$file" ] || { fail "$name: not found"; return; }
  fm=$(frontmatter "$file")
  [ -n "$fm" ] || { fail "$name: missing or incomplete frontmatter"; return; }
  for key in "$@"; do
    grep -q "^$key:" <<< "$fm" || { fail "$name: missing $key field"; return; }
  done
  pass "$name"
}

echo "Agents, skills and commands"
for n in "${EXPECTED_AGENTS[@]}"; do component "agents/$n.md" "$PLUGIN_ROOT/agents/$n.md" name description tools; done
for n in "${EXPECTED_SKILLS[@]}"; do component "skills/$n/SKILL.md" "$PLUGIN_ROOT/skills/$n/SKILL.md" name description; done
for n in "${EXPECTED_COMMANDS[@]}"; do component "commands/$n.md" "$PLUGIN_ROOT/commands/$n.md" description; done

for f in "$PLUGIN_ROOT"/agents/*.md; do
  n=$(basename "$f" .md)
  in_list "$n" "${EXPECTED_AGENTS[@]}" || fail "agents/$n.md is not in EXPECTED_AGENTS"
  for sk in $(frontmatter "$f" | sed -n 's/^skills:[[:space:]]*//p' | tr -d '[]"' | tr ',' ' '); do
    [ -f "$PLUGIN_ROOT/skills/$sk/SKILL.md" ] || fail "$n.md preloads missing skill: $sk"
  done
done
for d in "$PLUGIN_ROOT"/skills/*/; do
  n=$(basename "$d")
  in_list "$n" "${EXPECTED_SKILLS[@]}" || fail "skills/$n is not in EXPECTED_SKILLS"
done
for f in "$PLUGIN_ROOT"/commands/*.md; do
  n=$(basename "$f" .md)
  in_list "$n" "${EXPECTED_COMMANDS[@]}" || fail "commands/$n.md is not in EXPECTED_COMMANDS"
done
echo

echo "Links, names and task text across files"
if command -v python3 >/dev/null 2>&1; then
  # Prints one line per problem, then "checked". A crash prints no "checked" and fails.
  PROBLEMS=$(python3 -I - "$PLUGIN_ROOT" <<'PYEOF'
import pathlib, re, sys

root = pathlib.Path(sys.argv[1])


def read(path):
    try:
        return (root / path).read_text(encoding='utf-8')
    except OSError:
        print(f'{path}: cannot be read')
        return ''


def prose_and_blocks(text):
    """Yield (line number, line, info string of the enclosing code block or None)."""
    fence = info = None
    for number, line in enumerate(text.splitlines(), 1):
        mark = re.match(r'\s*(`{3,}|~{3,})\s*(\S*)', line)
        if fence is None and mark:
            fence, info = mark.group(1), mark.group(2).lower()
        elif fence and mark and mark.group(1).startswith(fence) and not mark.group(2):
            fence = info = None
        else:
            yield number, line, info


def markdown(*folders):
    for folder in folders:
        for path in sorted((root / folder).rglob('*.md')):
            yield path, path.relative_to(root), path.read_text(encoding='utf-8')


# Links. An agent body is a prompt with no directory of its own, so a relative link in
# it leads nowhere; in a skill it is relative to the file.
for path, name, text in markdown('agents', 'skills'):
    for number, line, info in prose_and_blocks(text):
        if info is not None:
            continue
        for target in re.findall(r'\]\(<?([^)\s>]+)', line):
            if re.match(r'[a-z][a-z0-9+.-]*:|#|\$\{CLAUDE_PLUGIN_ROOT\}', target):
                continue
            if name.parts[0] == 'agents':
                print(f'{name}:{number}: relative link in an agent prompt: {target}')
            elif not (path.parent / target.split('#')[0]).exists():
                print(f'{name}:{number}: broken link: {target}')
for path, name, text in markdown('agents', 'skills', 'commands'):
    for number, line in enumerate(text.splitlines(), 1):
        for target in re.findall(r'(?:<plugin-root>|\$\{CLAUDE_PLUGIN_ROOT\})/([\w./-]+)', line):
            if not (root / target.rstrip('.')).exists():
                print(f'{name}:{number}: no such plugin file: {target}')

# Task text in shell code. Claude Code pastes $ARGUMENTS and $1 in before the shell reads
# the line, and Claude pastes <task>-style placeholders, so an apostrophe breaks the
# command and $(...) runs. Only the body of a quoted heredoc is safe for a placeholder.
SHELL = {'bash', 'sh', 'shell', 'zsh', 'console', '!'}  # ```! blocks run as they load
ARGUMENT = re.compile(r'\$ARGUMENTS\b|\$\{ARGUMENTS|\$\d')
TASK_TEXT = re.compile(r'<[^<>\n]*\b(?:task|topic|request|goal|intent|outcome|description|message)\b[^<>\n]*>', re.I)
for path, name, text in markdown('commands'):
    heredoc = None
    for number, line, info in prose_and_blocks(text):
        if info is None:
            heredoc = None
            for code in re.findall(r'!`([^`]+)`', line):
                if ARGUMENT.search(code) or TASK_TEXT.search(code):
                    print(f'{name}:{number}: task text in a shell command: {code}')
            continue
        if info not in SHELL:
            continue
        if ARGUMENT.search(line):
            print(f'{name}:{number}: task text in a shell block: {line.strip()}')
        elif heredoc is not None:
            if line.strip() == heredoc:
                heredoc = None
        elif TASK_TEXT.search(line):
            print(f'{name}:{number}: task text outside a quoted heredoc: {line.strip()}')
        else:
            start = re.search(r"<<-?\s*(['\"])([^'\"]+)\1", line)
            heredoc = start.group(2) if start else None

# Panelist votes on other reviewers' work, so it must not be able to change anything.
panelist = read('agents/Panelist.md')
front = panelist.split('\n---', 1)[0]
tools = re.search(r'^tools:(.*(?:\n[ \t]*-.*)*)', front, re.M)
tools = set(re.findall(r'[\w*:()-]+', re.sub(r'^\s*-\s', ' ', tools.group(1), flags=re.M))) if tools else set()
if tools != {'Read', 'Grep', 'Glob'}:
    print(f"agents/Panelist.md: tools must be exactly Read, Grep, Glob; found {', '.join(sorted(tools)) or 'none, which grants all'}")

# Verdicts and statuses. The workflow script is the source; the prompts must use its names.
workflow = read('workflows/implement-review-verify.js')
alphonse = read('agents/Alphonse.md')
lawliet = read('agents/Lawliet.md')
gates = read('skills/verification-gates/SKILL.md')
failures = read('skills/verification-gates/references/failure-handling.md')
orchestrate = read('commands/orchestrate.md')


def enum(pattern, where=workflow):
    """The names in the first list that the pattern captures."""
    found = re.search(pattern, where, re.M)
    return set(re.findall(r'\w+', found.group(1))) if found else set()


def section(text, heading):
    found = re.search(rf'^(##+) {re.escape(heading)}$(.*)', text, re.M | re.S)
    return re.split(rf'^#{{1,{len(found.group(1))}}} ', found.group(2), flags=re.M)[0] if found else ''


def same(what, expected, places):
    if not expected:
        print(f'workflows/implement-review-verify.js: cannot find the {what}')
        return
    for place, found in places.items():
        if found != expected:
            missing, extra = sorted(expected - found), sorted(found - expected)
            print(f'{place}: {what} differ from the workflow'
                  + (f"; missing {', '.join(missing)}" if missing else '')
                  + (f"; unknown {', '.join(extra)}" if extra else ''))


def rows(text):
    return set(re.findall(r'^\| `(\w+)`', text, re.M))


statuses = set(re.findall(r"finish\('(\w+)'", workflow))
returned = re.search(r'returns ((?:`\w+`(?:, | or )?)+)', section(gates, 'Result of a run'))
same('run statuses', statuses, {
    'skills/verification-gates/SKILL.md': set(re.findall(r'\w+', returned.group(1))) - {'or'} if returned else set(),
    'skills/verification-gates/references/failure-handling.md': rows(section(failures, 'What to do with each workflow status')),
    'commands/orchestrate.md': rows(section(orchestrate, 'What came back?')),
})
checks = enum(r"status: oneOf\(('passed'[^)]*)\)")
bullets = lambda text: {w for line in re.findall(r'^- (`\w+`(?: / `\w+`)*):', text, re.M) for w in re.findall(r'\w+', line)}
same('check statuses', checks, {
    'agents/Alphonse.md': bullets(section(alphonse, 'Status of each check')),
    'agents/Lawliet.md': bullets(section(lawliet, 'Checks')),
    'skills/verification-gates/SKILL.md': rows(section(gates, 'Status of a check')),
})
bold = lambda text: set(re.findall(r'^- \*\*(\w+)\*\*', text, re.M))
overall = enum(r'overall: oneOf\(([^)]*)\)')
same('overall verdicts', overall, {
    'agents/Alphonse.md (report)': enum(r'^### Overall: \[([^\]]*)\]', alphonse),
    'agents/Alphonse.md (definitions)': bold(section(alphonse, 'Overall verdict')),
    'skills/verification-gates/SKILL.md': bold(section(gates, "Alphonse's verdict")),
})
verdicts = enum(r'verdict: oneOf\(([^)]*)\)')
same('review verdicts', verdicts, {
    'agents/Lawliet.md': enum(r'^\[(\w+ \| \w+)\]$', lawliet),
    'agents/Panelist.md': enum(r'^Verdict: (.*)$', panelist),
})
same('votes', enum(r'vote: oneOf\(([^)]*)\)'), {'agents/Panelist.md': bold(section(panelist, 'Voting'))})

# A verdict-like word that nobody emits, such as a retired one. BLOCKED and ADVISORY are
# Codex verdicts; a Claude agent that writes BLOCKED would not be understood.
VERDICT = re.compile(r'\b(?:[A-Z]+_)*(?:VERIFIED|FAILED|BLOCKED|APPROVED|CHANGES|COVERED|DIVERGENCE)(?:_[A-Z]+)*\b')
for path, name, text in markdown('agents', 'commands', 'skills/verification-gates'):
    known = overall | verdicts | ({'BLOCKED'} if name.parts[0] != 'agents' else set())
    for number, line in enumerate(text.splitlines(), 1):
        for word in VERDICT.findall(line):
            if word not in known:
                print(f'{name}:{number}: unknown verdict name: {word}')
        if re.search(r'`divergence`|\*\*divergence\*\*|divergence cap', line, re.I):
            print(f'{name}:{number}: the divergence status was removed')
print('checked')
PYEOF
  )
  while IFS= read -r line; do
    if [ "$line" != "checked" ] && [ -n "$line" ]; then fail "$line"; fi
  done <<< "$PROBLEMS"
  case "$PROBLEMS" in
    checked) pass "links resolve, names agree, Panelist is read-only, no task text in shell code" ;;
    *checked) ;;
    *) fail "the cross-file checks crashed (see the error above)" ;;
  esac
else
  skip "cross-file checks (python3 is not installed)"
fi
echo

echo "Eval fixtures"
# An agent may run what a fixture creates, so a seeded bug has to be harmless.
DANGER=$(grep -nEw 'rm|rmdir|unlink|shred|truncate|dd|mkfs|mv|kill|pkill|sudo|curl|wget|push|-delete|rmtree' \
  "$PLUGIN_ROOT"/evals/*/fixture.sh "$PLUGIN_ROOT"/evals/bench/*/{fixture.sh,change.patch,proof.py} 2>/dev/null)
if [ -n "$DANGER" ]; then
  while IFS= read -r line; do fail "${line#"$PLUGIN_ROOT"/}: a fixture must not delete, stop or send anything"; done <<< "$DANGER"
else
  pass "no fixture can delete, stop or send anything"
fi
echo

# run_suite <interpreter> <file>: a suite that reports skipped tests counts as skipped,
# because "passed" would hide that they never ran.
run_suite() {
  local tool="$1" file="$2" name="${2#"$PLUGIN_ROOT"/}" out rc
  if ! command -v "$tool" >/dev/null 2>&1; then skip "$name ($tool is not installed)"; return; fi
  out=$("$tool" "$file" 2>&1 < /dev/null)
  rc=$?
  if [ "$rc" -ne 0 ]; then
    fail "$name (exit $rc); last lines:"
    tail -n 40 <<< "$out" | sed 's/^/      /'
  elif grep -qE '⚠ skipped|\(skipped=[0-9]+' <<< "$out"; then
    skip "part of $name: $(grep -E '⚠ skipped|\(skipped=[0-9]+' <<< "$out" | head -1 | sed 's/^ *//')"
  else
    pass "$name"
  fi
}

if [ "$SUITES" = true ]; then
  # Found by name, so a new suite can't be forgotten here.
  echo "Test suites"
  for f in "$PLUGIN_ROOT"/scripts/test-*.sh "$PLUGIN_ROOT"/hooks/scripts/test-*.sh; do run_suite bash "$f"; done
  for f in "$PLUGIN_ROOT"/scripts/test-*.js "$PLUGIN_ROOT"/scripts/model-check-*.js; do run_suite node "$f"; done
  for f in "$PLUGIN_ROOT"/scripts/*/test_*.py; do run_suite python3 "$f"; done
  echo
fi

echo "============================================"
echo "Failed: $FAILED, skipped: $SKIPPED"
if [ "$FAILED" -gt 0 ] || { [ "$STRICT" = true ] && [ "$SKIPPED" -gt 0 ]; }; then
  echo "✗ Validation failed"
  exit 1
fi
if [ "$SKIPPED" -gt 0 ]; then
  echo "✓ Nothing failed, but the skipped checks above did not run"
else
  echo "✓ All checks passed"
fi
