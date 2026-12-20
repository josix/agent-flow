---
name: exploration-strategy
user-invocable: false
description: How to scope a codebase exploration and choose between grep, code retrieval, session history and the web. Use when planning or briefing an exploration of an unfamiliar codebase, or when running /orchestrate Phase 1.
---

# Exploration Strategy

Explore until you can act, then stop. Riko's own rules are in his agent definition; this skill is for
whoever scopes the exploration or does it without him.

## Which tool answers which question

| Question | Use |
|---|---|
| Where is this exact name, string or file? | grep or glob |
| Who calls or imports this? | grep for the symbol; retrieval can miss callers |
| Where is this topic handled, when you don't know the names? | retrieval, if installed, then read the live files |
| Is it really absent? | grep; an empty retrieval result proves nothing |
| How was similar work done before? | session history ([agentsview-usage](../agentsview-usage/SKILL.md)) |
| What does this library or standard say? | web search and fetch |
| What did the running system do? | logs, metrics, effective config ([perception](../evidence-driven-work/references/perception.md)) |

Run independent searches together. Split the work across several explorers only when the areas are
separate, and give each one its own area.

## How far to go

- Known target: read it, its callers and its tests.
- Unknown target: locate it broadly first, then follow the entry point through to the effect.
- Shared code, public interfaces or data formats: find every user of it before anything changes.

Stop when you can name the files involved, the pattern to follow, what depends on them and how the result
would be tested, or when new searches only return files you already know.

## References for `/orchestrate`

- [Deep-dive reuse](references/deep-dive-reuse.md): `--use-deep-dive` in Phase 1
- [Swarm exploration](references/swarm-exploration.md): several explorers, challenged findings and repeated rounds, for
  audits and wide changes
- [Context preambles](references/context-preambles.md): the lines to add to Riko, Senku and Lawliet
  dispatches when session history or retrieval is available
