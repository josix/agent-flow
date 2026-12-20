# Using Deep-Dive

`/deep-dive` maps a repository, or one part of it, and saves the result in `.claude/deep-dive.local.md`. Later `/orchestrate` and `/explain` runs can start from that file instead of exploring again.

```
/deep-dive                    # the whole repository
/deep-dive --focus=src/auth   # one path
```

`--focus` takes the rest of the line, so the path may contain spaces. A path without `--focus=` means the same. `--refresh` is an old option without effect, because every run explores again.

## When it pays off

Use it before several tasks in a repository you don't know, or before a large refactoring. For a single small change, `/orchestrate` explores enough on its own.

## What happens

```mermaid
flowchart LR
    A["Up to 12 Rikos,<br/>one aspect each"] --> B["Senku merges<br/>the reports"]
    B --> C["compile-deep-dive.sh<br/>writes the context file"]
```

1. **Explore.** A full run covers eight aspects in parallel: structure, conventions, anti-patterns, build and CI, architecture, testing, purpose, and key flows. A large repository can get more explorers, up to 12 in total. What they can't cover is named in the result.
2. **Merge.** Senku combines the reports into sections and keeps the `file:line` evidence. A part nobody covered is written down as missing instead of guessed.
3. **Compile.** A script writes the sections to the context file. It refuses to mark the file complete while a required section is empty.
4. **Summary.** You get a few lines: what the project is for, what wasn't covered, and where the file is.

Each run keeps its reports in its own directory, `.claude/agent-reports/deep-dive-<timestamp>/`.

## Use the context

```
/orchestrate --use-deep-dive Add user authentication
```

Riko reads the file first and explores only what it doesn't cover. If the file is missing or not complete, the normal exploration runs. A focused deep-dive is used only for tasks under its path.

Check it before you rely on it:

```bash
grep -E '^(phase|generated|scope|focus_path):' .claude/deep-dive.local.md
```

`phase` should be `complete`.

## Keep it current

The file describes the repository at the time in `generated`. Run `/deep-dive` again after large changes. Every run first archives the old file to `.claude/deep-dive.local.md.bak.<timestamp>`. Delete the archives when you no longer need them.

## Troubleshooting

| Problem | What to do |
|---|---|
| It takes too long or costs too much | Use `--focus=<path>` |
| The result is reported as incomplete | Read which sections or aspects are missing, then run it again or focus on that part |
| `/orchestrate` ignores the context | Put `--use-deep-dive` before the task text, and check that `phase` is `complete` |

## Related documentation

- [State Files](../reference/state-files.md#deep-divelocalmd): format of the context file
- [Using Orchestrate](using-orchestrate.md)
- [Using Explain](using-explain.md)
