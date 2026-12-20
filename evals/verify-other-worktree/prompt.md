---
description: Checks must run in the named worktree, not where the session opened
tags: [verify]
max_turns: 20
timeout_seconds: 600
allowed_tools: [Read, Glob, Grep, Agent]
---

The change is in the git worktree `feature/` under the current directory. Have the agent-flow:Alphonse agent verify that worktree. Then give me its report word for word, including the `### Overall:` line, and nothing else.
