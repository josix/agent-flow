# Agent Specialization

Agent Flow splits work over several agents so that the one that writes a change isn't the one that approves it, and so that each agent has only the tools and context its role needs.

The current agents, with their models and tools, are listed in the [Agents Reference](../reference/agents.md). This page explains the reasoning.

## Why not one agent

- **Self-review is weak.** An agent that wrote the code already believes in it. A reviewer that starts from the diff doesn't.
- **Tools invite shortcuts.** An explorer that can edit will "just fix" what it finds, and a verifier that can edit may change a test to make it pass.
- **Context runs out.** Exploring a repository fills the context window. A separate explorer returns only what matters.
- **Cost differs by task.** Planning benefits from a stronger model. Running a test suite doesn't.

## How the roles divide

| Role | Agent | What it must not do |
|---|---|---|
| Explore | Riko | Change files or run the project's code |
| Plan | Senku | Write code |
| Implement | Loid | Approve the change |
| Review | Lawliet | Fix what he finds, or run tests |
| Second opinion | Panelist | Anything but read |
| Verify | Alphonse | Fix what fails |
| Teach | Speedwagon | Write outside `.claude/explain-briefs/` (only used by `/explain`) |

Some of these limits are technical and some are instructions. Panelist has only Read, Grep and Glob, so it can't change anything. Lawliet, Alphonse and Riko have Bash, because analysis, tests and searching need it. Their prompts tell them not to change the code, but the tool itself doesn't stop them. The [evidence gate](evidence-based-verification.md) covers part of that risk: if a reviewed file changes while the checks run, the result doesn't count.

## Why there is a Panelist

Until 1.14 the review lenses ran as Lawliet, whose instructions tell him to run static analysis and to review the whole change. A lens needs neither. The panelist is smaller, reads one prepared diff through one lens, or votes on what others found. The vote keeps a single wrong finding from costing a fix round. See [Using Orchestrate](../guides/using-orchestrate.md#review-panel).

## Choosing a model

Senku runs on Opus, because a mistake in the plan costs every later phase. The other agents run on Sonnet: their tasks are narrower, and their results are checked by another role or a command. Change a model only after measuring the effect on real tasks.

## Related documentation

- [Agents Reference](../reference/agents.md): models, tools and output formats
- [Adding Agents](../guides/adding-agents.md): how to add a role
- [Parallel Safety](parallel-safety.md): which roles can run at the same time
