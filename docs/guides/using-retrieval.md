# Using Code Retrieval

[agentic-retrieval](https://github.com/josix/agentic-retrieval) is a separate, optional plugin that searches your project by topic. When it is installed, Riko, Senku and Lawliet can use it for broad questions such as "where is retry handled?", when they don't know the names to grep for. Agent Flow works the same without it, and doesn't install it for you.

## Install

You need [`uv`](https://docs.astral.sh/uv/). In Claude Code:

```
/plugin marketplace add josix/agentic-retrieval
/plugin install agentic-retrieval@agentic-retrieval-marketplace
/reload-plugins
```

Then [build the index once](#build-the-index-once). Until you do, agents use grep. The orchestrator tells the agents about retrieval when it can see the plugin's search tool. Setup of the optional search strategies is covered in the [agentic-retrieval documentation](https://josix.github.io/agentic-retrieval/).

## What agents may call

| Tool | Agents | Purpose |
|---|---|---|
| `search_domain_context` | Riko, Senku, Lawliet | Return matching `path:line` spans |
| `index_status` | Riko, Senku, Lawliet | Show which indexes exist and whether they are stale |
| `index_project` | None | Build indexes, see below |

The full tool names start with `mcp__plugin_agentic-retrieval_retrieval__`. Loid, Alphonse, Panelist and Speedwagon have no access.

Agents are told to:

- check `index_status` first, and use grep when there is no index, because the first search would build one
- pass `stale_ok=true` and leave `build_missing` off, so that a search doesn't start a long build
- treat a hit as a lead and read the live file before citing it
- use grep to find callers and to confirm that something doesn't exist

No agent has to start with retrieval. For an exact name or string, grep is better.

## Build the index once

Installing the plugin isn't enough: without an index, the agents skip retrieval. Build it once per project, in the directory where you open Claude Code. Ask the main session:

```
Run index_project for this project
```

The plugin's `/retrieval` command works too. Keyword search is enough for agents to start using it. The other strategies take longer, can take minutes on a large repository, and may download a model. That is why no agent starts a build.

To check, ask the main session to call `index_status`. The indexes are in `.agentic-retrieval/` in your project and contain text from your files. Agent Flow adds that directory to the [managed `.gitignore` block](../reference/state-files.md#generated-artifacts-gitignore) and leaves it out of reviews.

## Limits

- **Worktrees.** The index describes the directory where the session was opened. When a run works in another worktree, the orchestrator doesn't offer retrieval, because it would return the wrong copy of the code.
- **Staleness.** With `stale_ok=true` the index isn't refreshed, so recent edits can be missing. Ask the main session to run `index_project` again after large changes.
- **An empty result proves nothing.** The code may be new, excluded, or worded differently.
- **Leftover graph output.** If your project still has a `graphify-out/` directory, it is indexed and dilutes the results. Delete it if you no longer need it.

## Turn it off

Disable or uninstall the plugin:

```
/plugin disable agentic-retrieval@agentic-retrieval-marketplace
```

To delete the indexes, remove `.agentic-retrieval/` in the project.

## Related documentation

- [Agents Reference](../reference/agents.md): tools per agent
- [Using AgentsView](using-agentsview.md): search past sessions instead of code
- [Design Decisions](../architecture/design-decisions.md): ADR-017, why retrieval replaced the knowledge graph
