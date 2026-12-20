# Research Short-Circuit (report-only route)

Read by `/orchestrate` on the report-only route: right after Phase 1 when Senku is skipped, otherwise after step 1
(escalation) of Phase 2. `<plugin-root>` is the plugin path and `<run directory>` the path printed at the start of the
run. Replace every `<...>` value yourself, because shell variables don't survive from one Bash call to the next.

**When it applies:** nothing is to be changed. `task_complexity` in the state file is `research` or `exploratory`, or
`report_requested` is `true`, which means that a report is all the user asked for. If they also want code changed,
continue with Phase 3. Implementation, review and verification are skipped here. Senku still runs, except for
`exploratory` without a requested report, because a `research` report must have a Plan section.

## 1. Create the report file

`--scope` is `exploratory` for that tier and `research` for every other. The goal is the user's text, so pass it
through a quoted heredoc: inside quotes on the command line an apostrophe would break the command, and
backticks or `$(...)` would run. If the goal contains the terminator line, use another one.

```bash
IFS= read -r -d '' GOAL <<'REPORT_GOAL_END_7c1e' || true
<intent.goal>
REPORT_GOAL_END_7c1e
bash "<plugin-root>/scripts/init-research-report.sh" --scope <research|exploratory> --goal "$GOAL"
```

It prints the report path. Use that value for `<report-path>` below.

## 2. Fill it

Write each section with the Write tool to its own file in the run directory, then compile them. Agent text goes in
files for the same reason as the goal. The directory belongs to this run alone, so a section you forgot is a missing
file and not the text of an earlier report.

```bash
D='<run directory>' && bash "<plugin-root>/scripts/compile-research-report.sh" \
  --report-path '<report-path>' \
  --summary-file "$D/report-summary.md" \
  --findings-file "$D/report-findings.md" \
  --plan-file "$D/report-plan.md" \
  --open-questions-file "$D/report-open-questions.md" \
  --sources-file "$D/report-sources.md" \
  --mark-complete
```

- **Summary:** one paragraph with the answer first.
- **Findings:** what Riko, and Senku if he ran, established, with `file:line` or a URL for each claim.
- **Plan:** recommendations, or "N/A" for a plain exploration.
- **Open questions:** what stays unresolved, including every source that couldn't be reached.
- **Sources:** files read, URLs, commands.

If the script refuses `--mark-complete`, it names the empty sections. Fill those and run it again. If you have nothing
true to put there, compile without `--mark-complete` and treat the report as incomplete.

## 3. Close the state

Do this before the final report, because the report ends your turn and nothing after it would run. It records
Phases 1 and 2 here, since this route never reaches the step before Phase 3.

```bash
U="<plugin-root>/scripts/update-orchestration-state.sh"
bash "$U" --phase planning --gate-result passed --agent Riko
bash "$U" --phase implementation --gate-result <passed|skipped> --agent Senku
bash "$U" --phase review --gate-result skipped
bash "$U" --phase verification --gate-result skipped
bash "$U" --complete --gate-result skipped --agent Orchestrator --message-stdin <<'AGENT_FLOW_TEXT_END_5f0c'
Research report written: <report-path>
AGENT_FLOW_TEXT_END_5f0c
```

The last three are `skipped` because no code was changed or checked. If the report is incomplete, or the run stopped
on the way, run only the lines for the phases that finished, then the last one with `--complete --gate-result failed`
and the reason as the message.

## 4. Report

Tell the user the answer and where the report is. Choose the first line from the list "First line" in
`<plugin-root>/skills/evidence-driven-work/references/expression.md`. Then add the Intent Ledger
(`<plugin-root>/skills/verification-gates/references/intent-ledger.md`). If the report was marked complete, end with
this tag. `<orchestration-complete>` never appears on this route, because nothing was verified.

```
<research-report-complete>REPORT WRITTEN: <report-path></research-report-complete>
```

Git ignores the report through `.claude/*.local.*`, and it stays until the user deletes it.

## If the user then approves the plan

"Go ahead" after a report starts an implementation run; it isn't permission to edit in the main session, where
nothing would be reviewed or verified. The report run is closed, so start a new one from step 1 of `/orchestrate`,
with these differences:

1. **Initialize** with the approved work as the task and without flags. Flags typed for the report applied to that run
   only. If the user had typed `--codex`, say that it is off now and which command turns it on.
2. **Persist** the intent, and don't copy the old classification: it describes a report. Classify the change itself as
   `trivial`, `implementation` or `complex`, and set `--set-report-requested false`. Either old value would send the run
   straight back to this route.
3. **Choose the profile** for that tier and tell the user.
4. **Plan.** If the report has a plan that Loid can follow, pass its path as `plan`, in every profile. Otherwise run Phase 2 with the
   report as Riko's findings. The user's "go ahead" is the confirmation for a plan they have seen; a new plan for a
   `complex` task is confirmed as usual.
5. **Record Phases 1 and 2** as `passed`, since the report did that work, and continue with Phase 3.
