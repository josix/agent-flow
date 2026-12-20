---
name: task-classification
user-invocable: false
description: The task_complexity tiers that /orchestrate uses to choose its execution profile. Use when classifying a task for /orchestrate or deciding between a report and an implementation run.
---

# Task Classification

The tier tells `/orchestrate` how much planning and review a task needs. It measures scope and risk, not
code complexity.

| Tier | What it is | Files changed |
|---|---|---|
| `trivial` | A local change with no logic at risk: a typo, a comment, a constant | 0-1 |
| `exploratory` | Read-only: find, trace or explain code in this repository | none |
| `implementation` | A bounded change in one area | up to 5 |
| `complex` | A change across areas, or any high-risk change | 6 or more, or high risk |
| `research` | Read-only, and needs outside sources or a comparison of options | none |

A one-file change that alters behaviour is `implementation`, not `trivial`.

**High risk makes it `complex` whatever the file count**: authentication, authorization, encryption,
payments, database schema or data migration, breaking a public API, concurrency, or several services that
must change together. A mistake there is expensive or can't be undone.

## Deciding

- Count the files that must change, including tests and callers that need an update. Leave out generated
  files.
- Ignore "just", "simple" and "quick". They describe hope, not scope.
- For a request with several parts, take the highest tier among them. The two read-only tiers apply only when no
  part changes a file: "compare the options and build the best one" is `implementation` or `complex`.
- If you can't tell, let exploration find out, and classify again when the scope is known. Between two
  tiers, take the higher one.

| Request | Tier | Why |
|---|---|---|
| "Fix the typo in the README" | `trivial` | one file, no logic |
| "Where do we call the payments API?" | `exploratory` | read-only, inside the repository |
| "Add GET /users/preferences" | `implementation` | route, handler, service, tests |
| "Just add a column to orders" | `complex` | schema change |
| "Rename formatDate", used in 23 files | `complex` | many callers |
| "Which queue library should we use?" | `research` | needs outside sources |

## What happens next

`/orchestrate` turns the tier into an execution profile. Every run that changes code gets Lawliet's review and
Alphonse's verification, including `trivial` ones. `research` and `exploratory` end in a report instead; see
[research short-circuit](references/research-short-circuit.md).
