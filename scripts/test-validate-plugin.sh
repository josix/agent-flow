#!/bin/bash
# test-validate-plugin.sh - Tests for validate-plugin.sh: seed one violation at a time in a
# copy of the plugin and expect the validator to name it.
set -uo pipefail

PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAILED=0
ok() { echo "  ✓ $1"; }
miss() { echo "  ✗ $1"; FAILED=$((FAILED + 1)); }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
COPY="$WORK/plugin"
fresh() {
  rm -rf "$COPY"
  mkdir "$COPY"
  (cd "$PLUGIN_ROOT" && cp -R .claude-plugin agents commands skills workflows hooks scripts evals "$COPY/")
}
validate() { "$BASH" "$COPY/scripts/validate-plugin.sh" "$@" 2>&1; }
replace() { # <file> <old> <new>; fails when the old text is gone, so a seed can't silently do nothing
  python3 - "$COPY/$1" "$2" "$3" <<'PY' || miss "cannot seed $1: '$2' not found"
import sys
path, old, new = sys.argv[1:]
text = open(path, encoding='utf-8').read()
if old not in text:
    sys.exit(1)
open(path, 'w', encoding='utf-8').write(text.replace(old, new, 1))
PY
}
append() { # <file> <text>; LINE is where the text starts
  LINE=$(($(wc -l < "$COPY/$1") + 2))
  printf '\n%s\n' "$2" >> "$COPY/$1"
}
fresh
BASELINE=$(validate --static)
BASELINE_RC=$?

# One validator run checks many seeds, because each run takes seconds. Seeds that would
# hide each other go into separate batches.
EXPECTED=()
expect() { EXPECTED+=("$1"); }
check_batch() { # every expected message is reported now, and wasn't before the seeds
  local out rc message
  out=$(validate --static); rc=$?
  [ "$rc" -ne 0 ] || miss "exit 0 despite the seeds"
  for message in "${EXPECTED[@]}"; do
    if grep -qF -- "$message" <<< "$BASELINE"; then miss "already reported without the seed: $message"
    elif grep -qF -- "✗ $message" <<< "$out"; then ok "$message"
    else miss "not reported: $message"; fi
  done
  EXPECTED=()
  fresh
}

# shellcheck disable=SC2016  # literal $ and backticks are the point in the seeds below
{
echo "Test 1: links, paths, shell files and fixtures"
append skills/verification-gates/SKILL.md 'See [x](references/nope.md#part).'
expect "skills/verification-gates/SKILL.md:$LINE: broken link: references/nope.md#part"
append agents/Riko.md 'See [x](../skills/verification-gates/SKILL.md).'
expect "agents/Riko.md:$LINE: relative link in an agent prompt"
append commands/explain.md 'Run `${CLAUDE_PLUGIN_ROOT}/scripts/nope.sh`.'
expect "commands/explain.md:$LINE: no such plugin file: scripts/nope.sh"
replace hooks/hooks.json 'scripts/verify-completion.sh' 'scripts/gone.sh'
expect "hooks/hooks.json: no such plugin file: hooks/scripts/gone.sh"
chmod -x "$COPY/scripts/start-agentsview-mcp.sh"
expect "scripts/start-agentsview-mcp.sh is started directly, but it is not executable"
echo 'if then' > "$COPY/scripts/lib/broken.sh"
expect "scripts/lib/broken.sh: syntax error"
append evals/review-seeded-bug/fixture.sh 'rm -rf "$dir"/*'
expect "evals/review-seeded-bug/fixture.sh:$LINE:rm -rf"
append evals/bench/order-hold/change.patch '+os.unlink("order.py")'
expect "evals/bench/order-hold/change.patch:$LINE:+os.unlink"

check_batch

echo "Test 2: Panelist tools, verdict and status names"
replace agents/Panelist.md '"Glob"]' '"Glob", "Bash"]'
expect "agents/Panelist.md: tools must be exactly Read, Grep, Glob; found Bash, Glob, Grep, Read"
replace commands/orchestrate.md '| `unverified` |' '| `not-checked` |'
expect "commands/orchestrate.md: run statuses differ from the workflow; missing unverified"
replace skills/verification-gates/references/failure-handling.md '| `blocked` |' '| `stopped` |'
expect "skills/verification-gates/references/failure-handling.md: run statuses differ from the workflow; missing blocked; unknown stopped"
replace skills/verification-gates/SKILL.md '| `tool_missing` |' '| `no_tool` |'
expect "skills/verification-gates/SKILL.md: check statuses differ from the workflow; missing tool_missing; unknown no_tool"
replace agents/Alphonse.md '| NOT_VERIFIED]' ']'
expect "agents/Alphonse.md (report): overall verdicts differ from the workflow; missing NOT_VERIFIED"
replace agents/Lawliet.md '[APPROVED | NEEDS_CHANGES]' '[APPROVED | BLOCKED]'
expect "agents/Lawliet.md: review verdicts differ from the workflow; missing NEEDS_CHANGES; unknown BLOCKED"
replace agents/Panelist.md '**MODIFY**' '**AMEND**'
expect "agents/Panelist.md: votes differ from the workflow; missing MODIFY; unknown AMEND"
append commands/orchestrate.md 'Report COVERED_BY_LAWLIET.'
expect "commands/orchestrate.md:$LINE: unknown verdict name: COVERED_BY_LAWLIET"
append commands/orchestrate.md 'On `divergence`, ask the user.'
expect "commands/orchestrate.md:$LINE: the divergence status was removed"
check_batch
replace agents/Panelist.md 'tools: ["Read", "Grep", "Glob"]' 'effort: low'
expect "agents/Panelist.md: tools must be exactly Read, Grep, Glob; found none, which grants all"
replace workflows/implement-review-verify.js "finish('capped'" "finish('limited'"
expect "commands/orchestrate.md: run statuses differ from the workflow; missing limited; unknown capped"
rm "$COPY/scripts/start-agentsview-mcp.sh"
expect ".claude-plugin/plugin.json: no such plugin file: scripts/start-agentsview-mcp.sh"

echo "Test 3: task text in shell code"
append commands/explain.md '```bash
TASK="$ARGUMENTS"
```'
expect "commands/explain.md:$((LINE + 1)): task text in a shell block: TASK=\"\$ARGUMENTS\""
append commands/explain.md '```bash
init.sh "<topic>"
```'
expect "commands/explain.md:$((LINE + 1)): task text outside a quoted heredoc"
append commands/explain.md '```bash
init.sh <<END
<topic>
END
```'
expect "commands/explain.md:$((LINE + 2)): task text outside a quoted heredoc"
append commands/explain.md 'Now: !`init.sh $1`'
expect "commands/explain.md:$LINE: task text in a shell command: init.sh \$1"
check_batch
}
append commands/explain.md "\`\`\`bash
init.sh --task-stdin <<'END_1'
<topic>
END_1
\`\`\`"
OUT=$(validate --static)
if grep -q 'commands/explain.md:.*task text' <<< "$OUT"; then miss "a quoted heredoc is refused"; else ok "a quoted heredoc is fine"; fi
if grep -q '⚠ scripts/lib/.*not executable' <<< "$OUT"; then miss "asks for an execute bit on a sourced file"; else ok "sourced files need no execute bit"; fi
fresh

echo "Test 4: every failure is counted, and the run doesn't stop at the first"
rm "$COPY/commands/analyze.md" "$COPY/skills/prompt-refinement/SKILL.md"
cp "$COPY/agents/Loid.md" "$COPY/agents/Extra.md"
OUT=$(validate --static)
for m in "commands/analyze.md: not found" "skills/prompt-refinement/SKILL.md: not found" "agents/Extra.md is not in EXPECTED_AGENTS"; do
  if grep -qF "✗ $m" <<< "$OUT"; then ok "$m"; else miss "not reported: $m"; fi
done
if grep -q "^Failed: [0-9]" <<< "$OUT"; then ok "reaches the summary"; else miss "stopped early"; fi
fresh

echo "Test 5: suites that fail or skip"
rm -f "$COPY"/scripts/test-* "$COPY"/scripts/model-check-* "$COPY"/hooks/scripts/test-* "$COPY"/scripts/*/test_*.py
printf 'echo ok\n' > "$COPY/scripts/test-good.sh"
printf 'console.log("ok")\n' > "$COPY/scripts/model-check-good.js"
printf 'print("OK (skipped=7)")\n' > "$COPY/scripts/lib/test_part.py"
printf 'echo fine\n' > "$COPY/hooks/scripts/test-hook.sh"
OUT=$(validate)
RC=$?
[ "$RC" -eq "$BASELINE_RC" ] && ok "a skip alone doesn't change the exit code" || miss "exit $RC with only a skip"
grep -qF "⚠ SKIPPED: part of scripts/lib/test_part.py: OK (skipped=7)" <<< "$OUT" && ok "the skip is shown" || miss "the skip is hidden"
grep -q ", skipped: 1$" <<< "$OUT" && ok "the skip is counted" || miss "the skip isn't counted"
if validate --strict > /dev/null; then miss "--strict accepts a skip"; else ok "--strict fails on a skip"; fi
printf 'echo "why it broke"; exit 3\n' > "$COPY/scripts/test-good.sh"
OUT=$(validate)
grep -qF "✗ scripts/test-good.sh (exit 3)" <<< "$OUT" && grep -qF "      why it broke" <<< "$OUT" && ok "a failed suite shows its output" || miss "failed suite"
grep -qF "✓ scripts/model-check-good.js" <<< "$OUT" && ok "later suites still run" || miss "later suites did not run"

if [ "$FAILED" -eq 0 ]; then echo "✓ All tests passed"; else echo "✗ Failed tests: $FAILED"; exit 1; fi
