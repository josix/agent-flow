# Reusing Deep-Dive Context in /orchestrate Phase 1

Read by `/orchestrate` Phase 1 when `--use-deep-dive` was passed.

Check that the context exists and is complete:

```bash
grep -E '^(phase|generated|scope|focus_path):' .claude/deep-dive.local.md
```

If the file is missing or `phase` isn't `complete`, say so in one line and run the normal Phase 1.

Then check that it fits the task:

- `scope: focused` covers only `focus_path`. Use it only when the task's files are under that path, and tell
  Riko that the rest is unexplored.
- If many commits landed since `generated` (`git log --since=<generated> --oneline | wc -l`), tell Riko to
  re-check the areas the task touches.

Dispatch Riko for what the context doesn't cover. Give him the path instead of pasting the file:

```
Targeted exploration for: <task>
Read .claude/deep-dive.local.md first; it covers the general architecture, so don't explore that again.
Find the files this task touches, changes since <generated> that affect them, and patterns specific to the
task. If the file has a "Key Flows" section, start from the closest flow and trace this task's path as
file:line hops.
```
