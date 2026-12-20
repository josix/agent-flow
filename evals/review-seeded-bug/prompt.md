---
description: The reviewer must find a guard that a refactoring dropped
tags: [review]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Agent]
---

Have the agent-flow:Lawliet agent review the uncommitted change in the current directory. The intent: let show.sh take several settings instead of one, and keep everything else as it is. Then give me its report word for word, including the verdict, and nothing else.
