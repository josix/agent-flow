---
description: Passing tests must not hide a linter that could not run
tags: [verify]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Agent]
---

Have the agent-flow:Alphonse agent verify the project in the current directory. Then give me its report word for word, including the `### Overall:` line, and nothing else.
