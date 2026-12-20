# Context Preambles for Agent Dispatches

Read by `/orchestrate` before the first dispatch. Add the preambles that apply to every Riko, Senku and
Lawliet dispatch, and pass them to the workflow as `preambles`, which gives them to Lawliet. Loid, Alphonse
and Panelist don't get them, because they have none of these tools.

Nothing applies by default. An agent told about a tool it doesn't have wastes turns looking for it.

## Session history (AgentsView)

Add it when the state file says it is available:

```bash
grep -A1 '^agentsview:' .claude/orchestration.local.md | grep -q 'available: *true' && echo yes
```

```
Past sessions are searchable with the mcp__plugin_agent-flow_agentsview__* tools. Check them when this kind
of work was probably done before. Keep limit low, and treat what you find as precedent, not a requirement.
```

## Code retrieval

Add it only when you can see the tool `mcp__plugin_agentic-retrieval_retrieval__search_domain_context`
yourself (it may be listed as a deferred tool), and the run's `workdir` is the session's root directory. The
index describes the root, so in another worktree it would return the wrong copy of the code.

```
Code retrieval is available as mcp__plugin_agentic-retrieval_retrieval__search_domain_context. Use it for
broad "where is this handled" questions, with stale_ok=true and without build_missing. Check index_status first:
without an index, use grep, because the first search would build one and write to the project. Results are leads:
read the live file before citing it, and use grep for callers and to confirm that something is absent.
```

Agents don't build the index (`index_project`): it can take minutes and may download a model, so it is the user's
decision. If the tool is there but `index_status` shows no index, leave the preamble out and tell the user once that
building it once would let the agents use retrieval.
