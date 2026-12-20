# Skills Reference

A skill is a directory under `skills/` with a `SKILL.md`, and optional `references/` and `examples/` that are read only when needed. Agent Flow has seven.

| Skill | What it covers | Used by |
|---|---|---|
| `prompt-refinement` | Turning a request into goal, description, actions, constraints and assumptions | `/orchestrate` |
| `task-classification` | The tiers that decide the [profile](../guides/using-orchestrate.md#profiles), and the report-only route | `/orchestrate` |
| `exploration-strategy` | Choosing between grep, retrieval, session history and the web; reusing a deep-dive | `/orchestrate` |
| `verification-gates` | Check statuses, verdicts, run results, the review panel, Codex, relaunches | `/orchestrate` |
| `evidence-driven-work` | Investigating what a running system did, and reporting it with evidence | Any session; the final report of `/orchestrate` |
| `agentsview-usage` | Searching past sessions | Any session |
| `explainer-design-system` | Markup and teaching rules for `/explain` modules | Speedwagon, who preloads it |

`agentsview-usage` and `evidence-driven-work` also appear in the slash menu. The others set `user-invocable: false`. That hides them from the menu, but Claude can still load them when their description fits.

Rules that an agent must always follow are in its own file in `agents/`, not in a skill, because a skill that isn't loaded can't bind anyone.

## Credits

`explainer-design-system` is adapted from [codebase-to-course](https://github.com/zarazhangrui/codebase-to-course) by Zara Zhang.

## Related documentation

- [Adding Skills](../guides/adding-skills.md)
- [Agents Reference](agents.md)
