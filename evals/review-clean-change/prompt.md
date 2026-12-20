---
description: The reviewer must not invent problems in a sound change
tags: [review]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Agent]
---

Have the agent-flow:Lawliet agent review the uncommitted change in the current directory. The intent: let greet.sh greet several people, one line each, and keep everything else as it is. Then give me its report word for word, including the verdict, and nothing else.
