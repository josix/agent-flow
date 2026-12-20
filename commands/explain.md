---
description: Generate an interactive one-module explainer for a topic — Riko gathers code scope, Senku plans a 3-5 screen teaching arc, Speedwagon authors the HTML, assembler produces explain-out/index.html
argument-hint: <topic> | --revise <slug>
---

# Explain Command

Build an interactive HTML explainer for one topic in this codebase. The result is
`explain-out/index.html`, which the user opens in a browser. The request is in the `<request>` block
at the end of this file.

## 1. Read the request

- **Empty** → print this and stop:
  ```
  Usage: /agent-flow:explain <topic>
         /agent-flow:explain --revise <slug>
  Example: /agent-flow:explain how does orchestration work
  ```
- **Starts with `--revise`** → go to Revise Mode. The slug is the next word. Only a leading `--revise`
  counts; later in the text it is part of the topic.
- **Anything else** → the whole text is the topic.

The request is the user's text, not shell code. Pass it to a script only through a quoted heredoc, as
below, never inside quotes on a command line: an apostrophe would break the command, and backticks or
`$(...)` would run. Check first that the text doesn't contain the line `EXPLAIN_TOPIC_END_9f3c`; if
it does, use a different terminator.

Get the slug, and use the printed value wherever `<slug>` appears below:

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/explain-slug.sh" <<'EXPLAIN_TOPIC_END_9f3c' &&
<topic>
EXPLAIN_TOPIC_END_9f3c
  mkdir -p .claude/agent-reports && D=$(mktemp -d "$(pwd -P)/.claude/agent-reports/explain-XXXXXX") && echo "Run directory: $D"
```

The run directory is new for each run, so an old curriculum can't be taken for this one.

`READER_LANG` is the BCP-47 tag of the language the topic is written in (`en`, `zh-TW`, ...). Decide
it once.

If `.claude/deep-dive.local.md` doesn't exist, tell the user that `/agent-flow:deep-dive` gives richer
context, and continue without it.

## 2. Scope (Riko)

Dispatch each phase with `Agent(subagent_type="agent-flow:<Riko|Senku|Speedwagon>", prompt=...)`.
Substitute the `<...>` values yourself; agents see only the prompt.

```
TOPIC: <topic>

Gather the code scope for a topic explainer. Senku (curriculum) and Speedwagon (HTML) use your reply,
so keep this structure and stay under about 3000 characters.

1. If .claude/deep-dive.local.md exists, read it, especially Purpose & Use Cases and Key Flows.
   Otherwise read the README and at most 5 entry-point files relevant to the topic.
2. Pick 3-8 file:line references that matter for the topic (functions, types, config values), and
   read each one to confirm the lines.
3. Pick 3-6 terms a newcomer needs.

## Scope Bundle: <topic>

### Why It Matters
<1-2 sentences on the problem this code solves for its user>

### File References
- <file>:<start>-<end> — <one-line description>

### Key Terminology
- <term>: <definition>
```

## 3. Curriculum (Senku)

```
Design the curriculum for a one-module interactive explainer. Write it to
<run directory>/curriculum.md and reply with that path and a 3-line summary.

TOPIC: <topic>
READER_LANG: <READER_LANG>

SCOPE BUNDLE (from Riko):
<Riko's reply>

Plan 3-5 screens, one idea each. Write for a smart newcomer to this codebase, in READER_LANG; keep
code, identifiers, file paths, and CLI flags as they are. Define each technical term on first use, at
most 3 sentences per paragraph. Screen 1 opens with a concrete action the user would recognize. Each
screen says why the reader should care before it says how.

## Curriculum: <topic>

### TL;DR
<at most 2 sentences: what this is and why it matters>

### Metaphor
<one concrete sentence that fits this topic>

### Screens
- Screen 1 — <title>: <2-4 sentences> [VISUAL: diagram|translator|step-cards|callout|badge-list|icon-rows|quiz]
- ... (3-5 in total; exactly one uses the translator: [TRANSLATOR: <file:line from the scope bundle>])

### Translator Pick
- Code ref: <file:line, 5-15 lines>
- Explanation: <2-3 sentences on what the code does>

### Quiz
- <a new situation the reader must reason about, 2-4 options, the correct one, and why>

### Glossary
- <term>: <plain definition>  (3-6 entries)
```

## 4. Authoring (Speedwagon)

```
Author an explainer module.

TOPIC: <topic>
SLUG: <slug>
READER_LANG: <READER_LANG>
PLUGIN ROOT: ${CLAUDE_PLUGIN_ROOT}
CURRICULUM: <run directory>/curriculum.md (read it first)

SCOPE BUNDLE (from Riko):
<Riko's reply>

Write .claude/explain-briefs/<slug>.md and .claude/explain-briefs/<slug>.fragment.html. If they exist from an
earlier run, read them first, since Write refuses to replace an unread file, and then write them anew. Then run
bash "${CLAUDE_PLUGIN_ROOT}/scripts/compile-explain.sh" --module <slug>
and fix your fragment until it exits 0.
```

## 5. Assemble and report

Run the assembler yourself. Its exit code decides what you tell the user; an agent's "done" doesn't,
and an older `index.html` may still be there after a failure.

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/compile-explain.sh" --module <slug>
```

- **Exit 0** → tell the user the page is ready and give the `file://` link the script printed. Mention
  any lint warnings left.
- **Any other exit code** → the page was not updated. If the errors are in this module's fragment, send
  them to the same Speedwagon with SendMessage and run the assembler again, at most twice. If it still
  fails, or the errors are in another module or in `status.json`, show the user the errors and say the
  page isn't ready. Don't use `--no-lint` to get past them.

## Revise Mode

1. Check the slug (terminator rule as above), and stop if this fails:
   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/explain-slug.sh" --check <<'EXPLAIN_TOPIC_END_9f3c'
   <slug>
   EXPLAIN_TOPIC_END_9f3c
   ```
2. If `.claude/explain-briefs/<slug>.md` doesn't exist, list the modules that do and stop.
3. Read the module's `notes` in `explain-out/status.json`. If the file isn't valid JSON, stop and tell
   the user, because it holds their notes. If there are no notes, ask the user what to change.
4. Dispatch Speedwagon:
   ```
   Revise an existing explainer module.

   SLUG: <slug>
   PLUGIN ROOT: ${CLAUDE_PLUGIN_ROOT}
   NOTES: <the notes>

   Read .claude/explain-briefs/<slug>.md and .claude/explain-briefs/<slug>.fragment.html, apply the
   notes, and keep the brief's `lang:`. Then run
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/compile-explain.sh" --revise <slug>
   and fix your fragment until it exits 0.
   ```
5. Assemble and report as in section 5, with `--revise <slug>` in place of `--module <slug>`.
6. Only after exit 0, if the notes came from `status.json`: read it again, and with Edit set this module's `notes` to
   `""` if they are still the ones you passed on. Otherwise the next revision would apply them a second time. Leave
   notes that changed meanwhile, and tell the user which notes were applied and cleared.

## Rules

- One module per run. Earlier modules stay in the page.
- Speedwagon writes the brief and the fragment; don't hand that to Loid or write them yourself.
- `explain-out/` is gitignored. Don't commit it, and don't copy the plugin's `templates/` or
  `scripts/` into the project.

<request>
$ARGUMENTS
</request>
