# Swarm Exploration

Read by `/orchestrate` in Phase 1 for work where one explorer would miss things: an audit, a review of a whole
codebase, an inventory, or a `thorough` change across three or more separate areas. One Riko per area explores,
another tries to refute what matters, and rounds repeat until one brings nothing new. For a single question or a
known target, dispatch one Riko instead: the swarm costs many times as much and finds nothing more.

## Launch

Choose 2 to 6 areas that don't overlap, such as directories, layers or concerns, and that together cover the
intent. A round starts up to two agents per area, and there are at most three rounds by default: 12 agents for two
areas, 36 for six. Tell the user the areas and that number in one line before you start.

```
Workflow({ name: "agent-flow:explore-converge", args: {
  intent: "<the intent, word for word>",
  areas: [{ name: "<short name>", focus: "<what to look at, and which questions to answer>" }],
  workdir: "<Workdir printed by init>",
  preambles: "<the preambles for Riko, or empty>"
}})
```

Pass real JSON values. The launch results mean the same as for the main workflow. If the user declines it, ask how
to go on. If workflows aren't available, dispatch one Riko per area in one turn, and say that the findings were
neither challenged nor repeated until nothing new came.

## Result

| `status` | Meaning |
|---|---|
| `converged` | In the last round everyone answered, every key finding got a verdict, and nothing new was confirmed. It is a good sign, not a proof that nothing is missing |
| `capped` | The last round still confirmed something new, or part of it was lost. Say so in the report, and offer to go on with the areas that `confirmed_in` of the last `history` entry names, and those that `degraded` lists for that round. See below |
| `blocked` | Bad arguments, or nobody answered: see `reason`. Earlier findings are still in the result |

- `findings` are confirmed by a second agent. Build the plan or the report on these.
- `unconfirmed` couldn't be settled. Check one yourself before you rely on it, or name it as open.
- `refuted` were rejected, with the reason. Mention one only when the user might expect it.
- `duplicates` name the confirmed finding they repeat; `earlier` means one in the file you passed as `known_file`. Look through them in an inventory, where every place counts.
- `minor`, `not_covered` and `degraded` go into the report as what was seen but not checked, what an explorer named as a
  gap at some point, and what was lost.

Write the result to `<run directory>/exploration.md` with the Write tool, and give Senku that path. If the
notification was cut, read the full result from the file it names first. An entry in `not_covered` may be a question
that only the user can answer: ask it once, before planning.

**Going on after `capped`.** With two or more areas, launch again with those areas and the path of the earlier result
as `known_file`. With one area, dispatch one Riko with that path, and name a report file for him; nobody challenges what
he adds, so say so. Write the new result to its own file, such as `exploration-2.md`, because it holds only what the
first one lacks. Give Senku and the report every file, with the newer one counting where it corrects an older one. Finding
ids start again in each file.

Nothing here changes code: fixes go through Phases 3-5, where one implementer keeps edits from overwriting each other.
