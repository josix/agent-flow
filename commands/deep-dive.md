---
description: Gather comprehensive codebase context using parallel exploration agents
argument-hint: "[--full | --focus=<path>]"
---

# Deep-Dive Command

Build a map of the codebase, or of one path in it, that later work can start from. Several Riko agents explore
different areas at the same time, Senku merges their reports, and a script compiles
`.claude/deep-dive.local.md`. The request is in the `<request>` block at the end of this file.

`/orchestrate --use-deep-dive` trusts a file marked complete instead of exploring again. A wrong or missing part in
it misleads every later run, so a gap you name is better than one you fill with a guess.

## 1. Read the request

- Empty or `--full`: the whole repository, scope `full`.
- `--focus=<path>`: only that path, scope `focused`. The path runs to the end of the request or to the next flag, so
  it may contain spaces. A bare path means the same.
- `--refresh`, alone or with one of these: an old option without effect, because every run explores again. Ignore it.
- Anything else: show the argument hint and stop.

The path is the user's text, not shell code, so it goes through the quoted heredoc below. In double quotes, backticks
or `$(...)` in it would run. If it contains the terminator line, use a different terminator.

## 2. Choose the explorers

| Aspect | What to find out |
|---|---|
| `structure` | Directory layout and what each part is for; monorepo or single package; entry points |
| `conventions` | Naming, style and error-handling rules, from config files, guides and the code itself |
| `antipatterns` | What the project forbids or warns about: documented rules, lint exceptions with their reason, DEPRECATED, TODO and FIXME notes that matter |
| `build-ci` | Build, test and release commands; CI pipelines; required tools and versions |
| `architecture` | Core modules, how they depend on each other, and how data moves between them |
| `testing` | Test framework, locations, naming, fixtures and mocks; what isn't tested |
| `purpose` | What this is in 1-2 plain sentences; the problems it solves and for whom; how it is used (library, CLI, service, plugin); which design decisions follow from that, with the source of each reason. Mark a claim that only the README makes as "per README (unverified)" |
| `key-flows` | 2-3 end-to-end flows, including one error path, each as 5-10 numbered `file:line` hops from entry point to effect, every hop read to confirm it; where errors are raised, retried, swallowed or time out; fragile spots such as global state, caches and ordering |

Use all eight for a full run. With a focus path, apply them to that path and leave out those with nothing to find
there. For a large repository, add explorers for single packages, languages or deep subtrees that the eight can't cover.

Use at most 12 explorers in total, however large the repository is. More run into the limit on concurrent agents, and
the synthesis has to read every report. If 12 can't cover everything, take the most important parts and list the rest
as not covered.

## 3. Initialize

```bash
IFS= read -r FOCUS <<'DEEP_DIVE_TEXT_END_8a41'
<focus path>
DEEP_DIVE_TEXT_END_8a41
[ -e "$FOCUS" ] || { echo "No such path: $FOCUS" >&2; exit 1; }
bash "${CLAUDE_PLUGIN_ROOT}/scripts/init-deep-dive.sh" --scope focused --focus-path "$FOCUS"
RUN_DIR="$(pwd -P)/.claude/agent-reports/deep-dive-$(date +%Y%m%dT%H%M%S)" && mkdir -p "$RUN_DIR" && echo "Run directory: $RUN_DIR"
```

For a full run, leave out the first four lines and use `--scope full` without `--focus-path`. An existing context
file is archived first. If init fails, show the error and stop.

Use the printed run directory wherever `<run-dir>` appears below. Each run has its own, so an old report can't be
taken for a new one.

## 4. Explore (Riko, in parallel)

Dispatch all explorers in one turn, because they don't depend on each other. Use
`Agent(subagent_type="agent-flow:Riko", prompt=...)` with this prompt:

```
DEEP-DIVE, aspect: <aspect>
Scope: <the whole repository | only <path>, plus what it directly depends on>
Find out: <the text from the table>

Other explorers cover: <the other aspects>. Stay on yours.
Cite file:line for every claim, and say what you looked for and didn't find.
Write the full report to <run-dir>/riko-<aspect>.md. Reply with that path and at most 10 lines: the main
findings and what you couldn't cover.
```

Wait for the completion notifications. If an explorer ends without a report, dispatch that aspect once more with a
narrower prompt. If that fails too, go on and name the aspect as not covered.

## 5. Merge (Senku)

Dispatch Senku with `Agent(subagent_type="agent-flow:Senku", prompt=...)`:

```
DEEP-DIVE SYNTHESIS. Read every report in <run-dir>/riko-*.md and merge them.
Scope: <scope>. Not covered: <aspects or parts without a report, or "nothing">

Write each section below to its own file in <run-dir>, as markdown without the section's own heading. State each fact
once, keep its file:line evidence, and where reports disagree, check the code or record the conflict. If nobody covered
a section, write what is missing instead of guessing.

- tech-stack.md, entry-points.md, key-patterns.md: one line each
- overview.md: the repository in a short paragraph
- purpose.md: what it is, the problems it solves, how it is used, and how the design serves that
- architecture.md: table Component | Location | Purpose, then the main dependencies
- key-flows.md: the flows as numbered file:line hops
- conventions.md: naming, testing, error handling
- antipatterns.md: what not to do, with the source of each rule
- gotchas.md: fragile spots, gaps in error handling, known failure modes
- quick-reference.md: table Task | Look Here
- agent-notes.md: what a later agent should know, and everything that wasn't covered

Reply with the list of files, a 3-line summary of purpose.md, and the open gaps.
```

## 6. Compile

```bash
cd '<directory where you ran init>' && D='<run-dir>' && bash "${CLAUDE_PLUGIN_ROOT}/scripts/compile-deep-dive.sh" \
  --tech-stack-file "$D/tech-stack.md" \
  --entry-points-file "$D/entry-points.md" \
  --key-patterns-file "$D/key-patterns.md" \
  --overview-file "$D/overview.md" \
  --purpose-file "$D/purpose.md" \
  --architecture-file "$D/architecture.md" \
  --key-flows-file "$D/key-flows.md" \
  --conventions-file "$D/conventions.md" \
  --antipatterns-file "$D/antipatterns.md" \
  --gotchas-file "$D/gotchas.md" \
  --quick-reference-file "$D/quick-reference.md" \
  --agent-notes-file "$D/agent-notes.md" \
  --mark-complete
```

Write an apostrophe in a path as `'\''`. If the script can't read a file or refuses `--mark-complete`, it names what
is missing and writes nothing. Ask the same Senku for it with SendMessage and run the script again. If it still fails,
report the deep-dive as incomplete, and don't put in filler text to get it marked complete.

## 7. Report

Tell the user in a few lines: what the project is for, what wasn't covered, and where the context is
(`.claude/deep-dive.local.md`, ignored by git). Then the next steps:

- `/agent-flow:explain <topic>`: a readable explainer of one topic
- `/agent-flow:orchestrate --use-deep-dive <task>`: start a task from this context

<request>
$ARGUMENTS
</request>
