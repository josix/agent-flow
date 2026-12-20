---
name: evidence-driven-work
description: Find out what a running system actually did, and report it with evidence. Use when investigating why something is slow, failing or ignoring a setting, when judging from measurements whether a change is worth making, when checking a change after it was deployed, or when writing a report, PR description or announcement that argues from such evidence. Not for ordinary code edits, code search, or running a project's tests.
---

# Evidence-Driven Work

Base claims on what the system actually did, and communicate them so a reader understands at a glance.

These habits sit one level above specific tools: the tools change per domain, the habits do not.

- Inside `/orchestrate`, the Phase 6 report follows sections 7 and 8, and goes to the user inline. It includes the Intent Ledger. The completion tag appears only when the run was verified, because it tells the user so.
- In a subagent, your role's output format wins: verdict lines, check lines and `file:line` findings keep their exact form and place. Where this skill says to ask the user, put the question or blocker in your report; the orchestrator asks.
- Searching code is [exploration-strategy](../exploration-strategy/SKILL.md); checks and verdicts are [verification-gates](../verification-gates/SKILL.md); precedent is [agentsview-usage](../agentsview-usage/SKILL.md).
- Commit and PR footers follow the user's or project's rule; this skill sets none.

## 1. Perceive: ask the system, not your model of it

Code shows what should happen; observation surfaces show what did. List the surfaces the domain offers before explaining any behaviour: effective config or state, execution plan, runtime metrics, history or audit log, events/logs/traces, the API behind a UI, and persisted state that outlives a restart.

- Configured is not effective. When a setting seems to do nothing, read the effective value, then find what overrides it (persisted state, a cache, precedence rules).
- Measure before optimizing. Rank by measured cost, not by the most plausible suspect.
- Pin down which instance is meant (run, stage, environment, project) before an expensive step; if the request has two readings, confirm in one line.
- Compare against a baseline window and state the sample size.
- If a default hides the effect you want to show, switch it off for a controlled window, restore it, and record the restore.
- Get evidence from the running system, the tests and the verification environment, not from code alone; a UI view supports numbers taken from its machine-readable source.
- Read the repo's own instructions and known traps before running anything; they say how to run and verify here.
- Without access: name the equivalent surface, say what it would answer, and ask the user for access or give them the exact command. If a tool or access is blocked, do not work around it or extract credentials. Do not delete data, discard work or force-push without confirmation.

Where to look in each domain: [perception](references/perception.md).

## 2. When you are wrong

- Retract a disproven hypothesis explicitly, in every place it was written.
- Correct an estimate in place and show it next to the measured value.
- Lead with what you could not verify; do not answer "yes, mostly" before checking.
- Rule out identity, permissions and environment before blaming the tool, and hand the user the exact command.
- After an interruption, do exactly what the restated request asks; do not resume the old plan.

## 3. Change

- One purpose per change set; split out unrelated work and anything that regresses.
- Gate scope on cost and benefit before building; drop scope that does not pay off.
- A switch is fine when it gates a rollout you will observe (safe default, log which path ran); it is not fine as a speculative bypass of a safety check.
- Derive limits from the real upstream cap, not a guess.
- Put shared logic in the shared place, with a test per consumer path.
- Roll risky changes out as a canary with a gated follow-up, a written rollback and a cleanup step.
- When the user applies infrastructure or production changes, give the narrowest exact command and its side effects.

Checklists for switches and canaries: [recovery and change](references/recovery-and-change.md).

## 4. Verify

Gates live in verification-gates; these are the habits around them.

- After deploying, verify in the target environment with the same metrics that motivated the change.
- For each acceptance criterion, name an observable and record pass or fail.
- Re-check anything that looks like a failure before reporting it; a cancellation is not a crash.
- Test the code you changed, not a stale installed copy.
- Test the realistic case, and say what the data cannot show.

Table and stale-copy check: [verification](references/verification.md).

## 5. Evidence

- Cite identifiers someone can follow: path, run or commit id, link, UTC timestamp.
- Quote the primary artifact rather than paraphrasing it.
- Give each screenshot or other artifact a caption: what to look at, and when it was captured.
- Put verification evidence where the decision is made (the PR or ticket) as scenario, result, evidence.

## 6. Argue

- Order: finding, mechanism, evidence, impact per path, options, recommendation.
- Explain the mechanism and the reason, not only the fix.
- Answer "is it worth it?" with impact per code path and the cost side; recommend against the change when the benefit is about zero.
- Weigh the user's proposal against the data and say plainly whether it addresses the bottleneck.
- Name the condition that would change the recommendation (a measurement, a threshold, a new constraint).

Worth-it table and cost side: [evidence and argument](references/evidence-and-argument.md).

## 7. Express

- Outcome first: a reader who stops after the first line still has the key point.
- Tell the full story: background, what changed, purpose and impact, plus the mechanism when it matters, each backed by real evidence.
- Explain domain terms on first use; write the sentence out instead of private shorthand or codes.
- Clarity over decoration: form carries no weight; use a table only for a real comparison.
- Do not be verbose: cut restatement, hedging and meta-commentary; relevance sets the length. A full narrative is compatible with this because it carries only what the reader needs.
- Reviews: one line per finding at `file:line`, no "what's good" section unless asked. Pages and proposals: plain layout, no pills, cards or stat tiles; cut ornament, never context or numbers.
- Let audience and venue set the detail; use the reader's language and register.
- A style reference shapes how you write and never appears in the content.
- A slogan does not replace the story; a one-liner is fine when asked for.

Templates and the list of first lines: [expression](references/expression.md).

## 8. Report and communicate

- First line: one of the outcomes under "First line" in [expression](references/expression.md). Then what changed (links, hashes), what was deliberately left alone and why, side effects, what is pending.
- External or irreversible writes (messages, comments, descriptions, publishing): draft first, show it, send only after explicit confirmation, honouring standing instructions. Local work needs no asking.
- When a decision changes, update every artifact that records it in the same turn.
