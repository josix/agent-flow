# Adding Skills

A skill is knowledge that Claude loads when a task calls for it. Use one for guidance that several tasks share. Put a rule that a certain agent must always follow in that agent's file instead, because a skill that isn't loaded can't bind anyone.

## 1. Create the directory

```
skills/api-design/
├── SKILL.md         # always loaded with the skill: rules and decision tables
├── references/      # optional: details, read only when needed
└── examples/        # optional
```

```markdown
---
name: api-design
user-invocable: false
description: Conventions for this project's REST API. Use when adding or changing an endpoint or an error response.
---

# API Design

| Rule | Good | Bad |
|---|---|---|
| Name resources with nouns | `/users` | `/getUsers` |

Error responses: [errors](references/errors.md)
```

- **Description.** It is what Claude reads to decide whether to load the skill. Name the situations, and keep it narrow: a skill that loads too often costs context in unrelated sessions.
- **`user-invocable: false`** hides the skill from the slash menu. Claude can still load it.
- **Length.** Keep `SKILL.md` to what is needed every time. Move anything that only one branch needs to `references/`.
- **Links.** Use paths relative to the file. The validator checks that they exist.
- **One source.** Link to an existing skill or reference instead of repeating it.

## 2. Say when it is read

A reference is read only if something points to it. Start it with who reads it and when, for example "Read by `/orchestrate` before every relaunch", and add the pointer in the command or skill.

Preload a skill with `skills:` in an agent file only if every dispatch of that agent needs it.

## 3. Register and check

1. Add the name to `EXPECTED_SKILLS` in `scripts/validate-plugin.sh`.
2. Add a row to the [Skills Reference](../reference/skills.md).
3. Run the checks:

```bash
bash scripts/validate-plugin.sh
claude plugin validate --strict .
```

Then try a task that should load the skill, and one that shouldn't.

## Related documentation

- [Skills Reference](../reference/skills.md)
- [Adding Agents](adding-agents.md)
