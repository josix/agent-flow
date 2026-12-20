# Intent Ledger

Read by `/orchestrate` Phase 6 and the research short-circuit. Emit this block before the completion tag, or at the end of the
report when the run isn't complete. It shows the user how their request was understood and what was decided on the way,
so they can spot a wrong turn.

Take the intent from `.claude/orchestration.local.md` and the rest from what happened in this run. Write "none recorded" for
an empty field. If something didn't happen, say so; don't fill a line because it looks better filled. On the research route,
write "not applicable (report only)" where a line concerns code changes.

```
## Intent Ledger

**Captured intent**
- Goal: <intent.goal>
- Constraints: <intent.constraints or "none recorded">
- Key assumptions: <intent.assumptions or "none recorded">
- Task complexity: <task_complexity>

**Decisions during this run**
- Clarifying question: <"asked: <question> → <answer>" | "none needed">
- Plan confirmation: <"confirmed" | "corrected: <what>" | "not asked (task was not complex)">
- Contradicted assumptions: <"none" | one line each: assumption → resolution>
- Deviations from the plan: <"none" | what and why>
- Match with the intent: <"confirmed by review" | "mismatch found: <what>, fixed in round N" | "mismatch still open: <what>">
- Checks that did not verify the change: <"none" | one line each: check, status, exact reason>
- Reviewers that did not run: <"none" | review_degraded entries>
```
