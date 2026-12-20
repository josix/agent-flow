# Design Decisions

Architectural Decision Records (ADRs) for Agent Flow. Each one describes the situation at the time it was written. Where a later decision changed it, a note at the top says so, and the original text stays.

| ADR | Status |
|---|---|
| [001](#adr-001-multi-agent-architecture) Multi-agent architecture | In force |
| [002](#adr-002-verification-first-philosophy) Verification first | In force, made concrete by 015 |
| [003](#adr-003-model-tier-strategy) Model tiers | In force |
| [004](#adr-004-hook-based-lifecycle) Hooks | In force, with fewer hooks |
| [005](#adr-005-state-file-design) State files | In force |
| [006](#adr-006-skill-system-architecture) Skill system | Partly superseded: no owners or registry |
| [007](#adr-007-tool-access-control) Tool access | In force, exceptions updated |
| [008](#adr-008-iteration-and-failure-handling) Iteration | Superseded by 011 and 015 |
| [009](#adr-009-graphify-knowledge-graph-integration) Graphify | Superseded by 017 |
| [010](#adr-010-personal-knowledge-base-integration) Personal knowledge base | Superseded by 017 |
| [011](#adr-011-execution-profiles-and-the-phases-3-5-workflow) Profiles and workflow | In force, manual path changed by 016 |
| [012](#adr-012-codex-co-review) Codex | Partly superseded by 014 and 016 |
| [013](#adr-013-agentsview-session-history-mcp) AgentsView | In force |
| [014](#adr-014-cross-examined-review-panel-codex-off-by-default) Review panel | In force, voting and roles updated |
| [015](#adr-015-evidence-gate) Evidence gate | In force |
| [016](#adr-016-one-implementation-of-the-review-loop) One review loop | In force |
| [017](#adr-017-optional-code-retrieval-instead-of-knowledge-graphs) Code retrieval | In force |
| [018](#adr-018-swarm-exploration-until-nothing-new-is-found) Swarm exploration | In force |
| [019](#adr-019-fresh-re-review-before-a-run-is-complete) Fresh re-review | In force |

## ADR-001: Multi-Agent Architecture

### Context

When building an AI-assisted development system, we need to decide between:
1. A single general-purpose agent handling all tasks
2. Multiple specialized agents with focused responsibilities

### Decision

**Use multiple specialized agents** with distinct roles, tools, and behavioral guidelines.

### Rationale

1. **Separation of Concerns**: Each agent has a clear responsibility
   - Exploration is separate from implementation
   - Implementation is separate from verification
   - This prevents shortcuts and ensures thoroughness

2. **Tool Restriction**: Agents only have tools they need
   - Explorers can't modify files (prevents accidental changes)
   - Implementers can't skip verification (no temptation)
   - Verifiers can't fix issues (forces handback)

3. **Model Optimization**: Different tasks need different capabilities
   - Strategic planning benefits from deeper reasoning (Opus)
   - Execution benefits from speed (Sonnet)
   - Cost is optimized by matching model to task

4. **Independent Verification**: Self-verification is unreliable
   - Agents reviewing their own work have inherent bias
   - Separate verifiers provide objective assessment

### Consequences

- **Positive**: Clear responsibilities, better verification, cost optimization
- **Negative**: More complexity, context passing overhead

### Alternatives Considered

1. **Single Agent with Modes**: One agent switching between modes
   - Rejected: No clear boundaries, self-verification issues

2. **Parallel Agents with Consensus**: Multiple agents vote on decisions
   - Rejected: Overhead without clear benefit for development tasks

---

## ADR-002: Verification-First Philosophy

### Context

LLMs can generate confident claims about task completion without actual verification. We need to determine how to handle this.

### Decision

**Require evidence, not claims.** Every significant assertion must be backed by actual command output.

### Rationale

1. **LLMs Hallucinate Completion**: Models report success based on patterns, not memories
   - "Tests pass" is easy to generate without running tests
   - Confidence doesn't correlate with accuracy

2. **Evidence is Verifiable**: Command output can be checked
   - Test results show actual pass/fail
   - Type errors are explicit
   - Build failures are undeniable

3. **Prevention Over Detection**: Better to require evidence than detect lies
   - Evidence requirements prevent false claims
   - Detection is unreliable with capable models

### Consequences

- **Positive**: Reliable completion status, caught errors, user confidence
- **Negative**: Slower workflows, more verbose output

### Alternatives Considered

1. **Trust Agent Claims**: Accept completion statements at face value
   - Rejected: High false positive rate, bugs ship

2. **Sample Verification**: Randomly verify some claims
   - Rejected: Inconsistent quality, some bugs slip through

---

## ADR-003: Model Tier Strategy

### Context

Different AI models have different capabilities and costs. We need to decide how to allocate models to tasks.

### Decision

**Use two model tiers:**
- **Opus** for strategic/planning tasks (Senku)
- **Sonnet** for exploration/execution/verification/authoring tasks (Riko, Loid, Lawliet, Panelist, Alphonse, Speedwagon)

> **Update:** Riko originally ran on Opus; it moved to Sonnet (`effort: medium`) because exploration is breadth-first search where speed matters more than deep reasoning.

### Rationale

1. **Opus Strengths**: Deep reasoning, complex analysis
   - Important for multi-step planning
   - Worth the cost for strategic decisions

2. **Sonnet Strengths**: Speed, clear task execution
   - Sufficient for well-defined implementation
   - Fast iterations for review cycles
   - Cost-effective for command execution

3. **Cost Optimization**: Not all tasks need maximum capability
   - Running tests doesn't require deep reasoning
   - Implementing a clear plan is straightforward
   - Save expensive model for high-value decisions

### Consequences

- **Positive**: Cost efficiency, appropriate capability matching
- **Negative**: Potential capability gaps, model switching overhead

### Alternatives Considered

1. **All Opus**: Use best model everywhere
   - Rejected: Excessive cost for simple tasks

2. **All Sonnet**: Use fast model everywhere
   - Rejected: Insufficient for complex exploration/planning

3. **Dynamic Selection**: Choose model per-task
   - Rejected: Complexity without clear benefit over role-based

---

## ADR-004: Hook-Based Lifecycle

!!! note "Updated after 1.14"
    The logging hooks (PostToolUse, SubagentStop, SessionEnd, and the PreToolUse entry for dispatches) are gone. SessionStart now records which commits exist instead of loading project context. Current hooks: [Hooks Reference](../reference/hooks.md).

### Context

We need to inject behavior at specific points in the Claude Code lifecycle for validation and guidance.

### Decision

**Use hooks at lifecycle events:**
- UserPromptSubmit: Prompt refinement (as of v1.8.0, a deterministic command-hook gate — skip or nudge — rather than an LLM prompt hook)
- PreToolUse: Path validation (`validate-changes.sh`) and dispatch logging
- PostToolUse, SubagentStop, SessionEnd: Observability logging only
- SessionStart: Context loading
- Stop: Completion gate (tests and type checks; skipped for doc-only changes; cached by fingerprint)

### Rationale

1. **Non-Invasive**: Hooks augment without modifying core behavior
   - Claude Code remains unchanged
   - Plugin adds capabilities through hooks

2. **Targeted Intervention**: Each hook has a specific purpose
   - Validation happens before operations
   - Logging happens around operations
   - Gates happen before completion

3. **Extensible**: New behaviors can be added via hooks
   - No core changes needed
   - Multiple hooks can run at same point

### Consequences

- **Positive**: Clean integration, extensible, targeted
- **Negative**: Limited to supported hook points, execution overhead

### Alternatives Considered

1. **Core Modification**: Modify Claude Code directly
   - Rejected: Not maintainable, version coupling

2. **Wrapper Approach**: Intercept all operations
   - Rejected: Too invasive, performance impact

---

## ADR-005: State File Design

### Context

Workflows span multiple agent interactions and need persistent state tracking.

### Decision

**Use YAML-frontmatter Markdown files** in `.claude/` directory:
- Human readable
- Machine parseable
- Git-ignorable
- Local, gitignored, re-initialized per run

### Rationale

1. **Dual-Purpose Format**: YAML for structured data, Markdown for logs
   - Frontmatter holds machine-parseable state
   - Body holds human-readable history

2. **Local Storage**: Files in `.claude/` directory
   - No external dependencies
   - Easy to inspect and debug
   - Can be safely deleted

3. **Session Scope**: Files are ephemeral
   - Not committed to git
   - Fresh state each session
   - No stale state issues

### Consequences

- **Positive**: Simple, debuggable, no dependencies
- **Negative**: No persistence across sessions (by design), file I/O overhead

### Alternatives Considered

1. **In-Memory State**: Keep state in conversation context
   - Rejected: Lost on context overflow, hard to debug

2. **Database Storage**: Use SQLite or similar
   - Rejected: Overkill for session-scoped state

---

## ADR-006: Skill System Architecture

!!! note "Partly superseded after 1.14"
    Skills no longer have owners, consumers or a registry. Rules that bind an agent moved into its own file, because a skill that isn't loaded can't bind anyone. Current skills: [Skills Reference](../reference/skills.md).

### Context

Domain expertise needs to be encoded and shared across agents.

### Decision

**Create skill modules** with:
- Owner agent (maintains the skill)
- Consumer agents (reference the skill)
- Reference materials (detailed documentation)
- Examples (worked scenarios)

### Rationale

1. **Ownership Model**: Clear responsibility for each skill
   - One agent owns each skill
   - Consumers reference but don't modify
   - Prevents conflicting guidance

2. **Documentation as Code**: Skills are markdown files
   - Version controlled
   - Easy to update
   - Human readable

3. **Hierarchical Structure**: SKILL.md + references + examples
   - Quick reference in main file
   - Deep dive in references
   - Practical guidance in examples

### Consequences

- **Positive**: Clear ownership, extensible, documented
- **Negative**: Potential inconsistency, maintenance burden

### Alternatives Considered

1. **Inline Prompts**: Embed all guidance in agent prompts
   - Rejected: Duplication, hard to maintain

2. **Shared Knowledge Base**: Single document for all agents
   - Rejected: No ownership, conflicting guidance

---

## ADR-007: Tool Access Control

!!! note "Updated after 1.14"
    The principle stands. Speedwagon also writes, but only its own explainer files, and Panelist is the first agent whose tools are strictly read-only. Current tools: [Agents Reference](../reference/agents.md).

### Context

Agents need different capabilities for their roles. Unrestricted access enables shortcuts.

### Decision

**Restrict tools per agent role:**
- Only Loid can Write/Edit
- Only Riko can WebSearch/WebFetch
- Only Senku writes plans (numbered markdown checklists; its Write is scoped to plan/report files — TodoWrite no longer exists on current models)

### Rationale

1. **Prevents Shortcuts**: Agents can't do others' jobs
   - Explorer can't "just fix it" while exploring
   - Verifier can't modify code to make tests pass
   - Planner can't skip to implementation

2. **Clear Boundaries**: Role is enforced by capability
   - Not just guidance but actual restriction
   - Agents don't need to resist temptation

3. **Audit Trail**: Actions map to responsible agents
   - File modifications came from Loid
   - Web research came from Riko
   - Plans came from Senku

### Consequences

- **Positive**: Clear boundaries, enforced specialization, accountability
- **Negative**: Requires handoffs, potential delays

### Alternatives Considered

1. **All Tools for All Agents**: Trust agents to use appropriately
   - Rejected: Temptation too strong, boundaries blur

2. **Request-Based Access**: Agents request tools as needed
   - Rejected: Overhead without clear benefit

---

## ADR-008: Iteration and Failure Handling

!!! note "Superseded"
    The bound is described in [ADR-011](#adr-011-execution-profiles-and-the-phases-3-5-workflow), and what may pass in [ADR-015](#adr-015-evidence-gate). `max_iterations` no longer exists.

### Context

Verification may fail, requiring iteration. We need to handle this gracefully.

### Decision

**Implement review-fix loops with a deterministic bound:**
- Blocking findings go back to Loid in one batch
- The bound is the profile's round cap (1 / 2 / 3) plus one conditional extra round, enforced by the workflow script (see ADR-011)
- `max_iterations` (default 10) is only recorded in the state file; no script enforces it
- At the cap the run reports "Open findings" and withholds the completion promise
- State tracks phase history

### Rationale

1. **Reality of Development**: Not all implementations pass first try
   - Tests may reveal bugs
   - Review may find issues
   - Iteration is normal

2. **Bounded Iteration**: Maximum prevents runaway
   - Round cap by profile, enforced in code
   - Chosen per task through the execution profile
   - Stops cleanly at the cap (status `capped`), listing open findings instead of claiming completion

3. **State Tracking**: History enables debugging
   - Each round logged
   - Failure reasons recorded
   - Pattern analysis possible

### Consequences

- **Positive**: Handles reality, bounded, debuggable
- **Negative**: May hit limit on complex tasks, overhead

### Alternatives Considered

1. **No Iteration**: Fail on first error
   - Rejected: Too strict, wastes progress

2. **Unbounded Iteration**: Keep trying until success
   - Rejected: Potential infinite loops, cost concerns

---

## ADR-009: Graphify Knowledge Graph Integration

!!! note "Superseded"
    Replaced by [ADR-017](#adr-017-optional-code-retrieval-instead-of-knowledge-graphs). The integration was removed after 1.14.

### Context

Agents exploring large codebases rely heavily on Grep and Read, which require knowing what to search for. Structural questions — "what imports this module?", "what is the blast radius of changing X?", "which community does this file belong to?" — are expensive to answer with text search alone.

### Decision

**Integrate graphify as a read-only MCP server** with access granted to Riko, Senku, and Lawliet only. Expose 7 graph query tools via the `mcp__plugin_agent-flow_graphify__*` prefix. Auto-detect `graphify-out/graph.json` at orchestration init via `detect-graph-context.sh` and write a `graph:` block into the state file.

### Rationale

1. **One-writer invariant**: Loid (writes code) and Alphonse (runs tests) must not query the graph. Loid's writes make the graph stale; Alphonse's verification cannot rely on graph freshness. Scoping graph access to read-only exploration/planning/review agents enforces this cleanly.
2. **MCP provides a clean integration boundary**: Tools appear natively in agent tool lists — no prompt engineering required, no bash scripts in tool chains.
3. **Graph queries complement grep, don't replace it**: Structural traversal (callers, communities, paths) belongs to graph tools; literal content and freshly-edited files belong to Grep/Read. The `graphify-usage` skill defines this boundary explicitly.

### Consequences

- **Positive**: Structural queries (blast-radius, module clustering, dependency mapping) become cheap; agents orient faster in unfamiliar codebases
- **Negative**: Graph can become stale after edits within a session; requires a build step (`/graphify`) before first use

### Alternatives Considered

1. **Embedding graph data in prompts**: Rejected — `graph.json` is thousands of nodes; token cost is prohibitive
2. **Giving all agents graph access**: Rejected — violates one-writer invariant; Loid querying a stale graph during implementation would produce misleading structural information

---

## ADR-010: Personal Knowledge Base Integration

!!! note "Superseded"
    Removed after 1.14 without a replacement, see [ADR-017](#adr-017-optional-code-retrieval-instead-of-knowledge-graphs).

### Context

Each orchestration session starts without memory of prior sessions, projects, or decisions. Users accumulate patterns, anti-patterns, and preferences across projects that are not available in any single repository.

### Decision

**Integrate a second MCP server for the user's personal knowledge base graph** (agents are wired to a user-registered `personal-kb` server), using the same 7-tool surface as graphify but pointed at `$AGENT_FLOW_PERSONAL_KB_PATH/graphify-out/graph.json`. Apply the same agent scoping as graphify: Riko, Senku, Lawliet have access; Loid and Alphonse do not.

### Rationale

1. **Separate graph avoids mixing concerns**: Project structure (current codebase) and personal notes (cross-project memory) are distinct knowledge domains. Keeping them in separate graphs allows independent refresh cycles and avoids contaminating structural queries with personal annotations.
2. **Same access pattern reduces cognitive load**: Agents already know the 7-tool graph API from `graphify-usage`. `personal-kb-usage` reuses the same tool names via the `mcp__personal-kb__*` prefix — only the query intent differs.
3. **Env-var config preserves portability**: The path to the personal KB is user-specific and outside the project. An env var (`AGENT_FLOW_PERSONAL_KB_PATH`) keeps the plugin project-agnostic.

### Consequences

- **Positive**: Cross-project recall (prior decisions, anti-patterns, style preferences) surfaces automatically during exploration and planning; pattern reuse across sessions
- **Negative**: Personal KB may be stale if the user hasn't re-run graphify on their notes recently; requires env var configuration to activate

### Alternatives Considered

1. **Inline notes in prompts**: Rejected — personal knowledge bases can be large; pasting them into task prompts is token-expensive and brittle
2. **Shared project graph**: Rejected — mixing project structure with personal annotations makes both harder to query accurately; separate graphs keep each domain clean

---

## ADR-011: Execution Profiles and the Phases 3-5 Workflow

!!! note "Updated"
    [ADR-016](#adr-016-one-implementation-of-the-review-loop) replaced the manual path with a short fallback. [ADR-019](#adr-019-fresh-re-review-before-a-run-is-complete) added fresh re-review passes before `complete`.

### Context

Running every phase for every task wastes time on trivial changes, and a model-driven fix loop can exceed its bound or drift between runs.

### Decision

The orchestrator picks an execution profile (`fast`, `standard`, `thorough`) from task tier and risk; there are no flags. Phases 3-5 run as the `workflows/implement-review-verify.js` workflow, which holds the round cap in code.

### Rationale

1. Light profiles skip Riko, Senku and Codex when the change is small; `thorough` runs everything.
2. A script enforces the cap, batches findings, and scopes re-review to the fix diff, so the bound does not depend on model judgment.

### Consequences

- **Positive**: proportional effort, deterministic bounds
- **Negative**: the workflow and the manual path in `commands/orchestrate.md` must be kept in sync

---

## ADR-012: Codex Co-Review

!!! note "Partly superseded"
    Codex is off by default since [ADR-014](#adr-014-cross-examined-review-panel-codex-off-by-default), and [ADR-016](#adr-016-one-implementation-of-the-review-loop) removed the Divergence Cap.

### Context

A single reviewer shares its model's blind spots.

### Decision

Add the OpenAI Codex CLI as an optional external reviewer under standard/thorough. It runs read-only (`-s read-only`), in parallel with Lawliet and Alphonse. Only `file:line`-cited ERROR/WARNING findings can block, and a Divergence Cap stops Codex-only standoffs.

### Rationale

1. A cross-vendor second opinion catches different defects.
2. Requiring citations keeps noise out of the fix loop.

### Consequences

- **Positive**: stronger review signal when available
- **Negative**: the diff leaves the machine (see the data boundary in [Using Codex Co-Review](../guides/using-codex-review.md)); availability-gated, with `AGENT_FLOW_NO_CODEX=1` opt-out

---

## ADR-013: AgentsView Session-History MCP

### Context

Agents repeat approaches that earlier sessions already tried or rejected.

### Decision

Ship an `agentsview` MCP server in `plugin.json`, available to Riko, Senku and Lawliet only. It degrades gracefully when the binary is missing or `AGENT_FLOW_NO_AGENTSVIEW=1` is set.

### Rationale

1. Prior-session recall informs exploration, planning and review.
2. Loid and Alphonse stay out, matching the graph integrations' scoping.

### Consequences

- **Positive**: proven approaches surface early
- **Negative**: needs the `agentsview` CLI

---

## ADR-014: Cross-Examined Review Panel (Codex Off by Default)

!!! note "Updated after 1.14"
    [ADR-019](#adr-019-fresh-re-review-before-a-run-is-complete) adds fresh passes in which the lenses read the whole change again. Lenses and votes now run as the read-only Panelist agent. Rejections are counted against all eligible voters, not only against the votes cast: an ERROR falls to more than half, a WARNING to half or more.

### Context

Codex co-review often did not run (expired login, worktrees outside the session directory, errors) while the run still reported complete, and Lawliet/Codex disagreements could only be settled by asking the user (the Divergence Cap).

### Decision

Make the default second opinion a panel of read-only Lawliet lenses (correctness, security, maintainability, tests) under standard/thorough. Every cited ERROR/WARNING is cross-examined by the reviewers who did not raise it; only a majority of their votes sends it to Loid (a tie keeps an ERROR, drops a WARNING). Codex is off unless enabled with `--codex` / `AGENT_FLOW_CODEX=1`; with a panel, its findings go to the vote. Reviewers that fail to run are returned as `review_degraded`.

### Rationale

1. Different angles catch different defects without the diff leaving the machine.
2. A vote by peers who read the code filters false positives before they cost a fix round, and settles disagreements without stopping for the user.
3. Reporting rejected findings with their votes keeps the user able to overrule the panel.

### Consequences

- **Positive**: review runs wherever Claude Code runs; disagreements resolve inside the round; review coverage is reported honestly
- **Negative**: more agent calls per round (one per lens plus one vote per reviewer with findings to judge); same-model reviewers can share blind spots, which `--codex` can offset

---

## ADR-015: Evidence Gate

### Context

A run could end as `complete` although nothing had been tested. Alphonse wasn't told which directory to check, his evidence was free text, and an environment block counted as a caveat on a verified run. Checks run in the wrong checkout passed as well.

### Decision

The workflow script decides from structured results whether the checks prove the change:

- A probe script fingerprints the target directory and the reviewed files, and writes the one diff that every reviewer reads. What the diff can't show is reported, not left unsaid.
- Alphonse and Lawliet return each check with its command, exit code, output and fingerprints.
- A result from another directory, on changed files, or without a command counts as no evidence.
- A new status, `unverified`, covers an environment block, a missing tool, failures older than the change, missing evidence, and a project without checks. It never completes and never goes to Loid.
- The orchestrator repeats the probe before it reports success.

### Rationale

1. "Nothing failed" and "it was checked" are different statements, and only the second one justifies the completion marker.
2. Comparing fingerprints catches honest mistakes, such as a shell that opened in another worktree. Those are the common case.
3. Sending a missing tool to Loid wastes fix rounds, since he can't install it.

### Consequences

- **Positive**: a completed run names a command that passed, in the right place, on the reviewed code
- **Negative**: runs that used to be reported as verified with a caveat now end as `unverified`
- **Negative**: the results are still reported by agents. The gate finds gaps and contradictions, not invented output

### Alternatives considered

1. **Let the script run the checks**: not possible, because workflow scripts have no shell or file access
2. **Keep the environment block as a caveat**: rejected, because readers took the completion marker as proof

---

## ADR-016: One Implementation of the Review Loop

### Context

Phases 3 to 5 existed twice: as the workflow, and as a manual procedure in `commands/orchestrate.md`. Each change had to be made in both, and only the workflow had tests. The Divergence Cap, a counter for standoffs between Codex and Lawliet, added a status, a state field and a separate user prompt, mostly for that manual path.

### Decision

- The workflow is the only full implementation. When workflows aren't available, a short fallback runs one review and one fix round, and the report says that the panel and Codex didn't run.
- If the user declines the workflow, the orchestrator stops and asks.
- The Divergence Cap and the `divergence` status are removed. With a panel, Codex findings go to the vote. Without one they block like Lawliet's, and a repeated Codex-only objection ends the run as `capped`. The user is then asked once.

### Rationale

1. Rules that exist twice drift apart, and the untested copy is the one that goes wrong.
2. A reduced fallback that says what it left out is more honest than an untested copy that claims the full review.
3. Declining a workflow is not consent to the same edits by another route.

### Consequences

- **Positive**: less text in the command, and one place for the rules, covered by scenario tests and a model check
- **Negative**: without workflows, the review is weaker than before

---

## ADR-017: Optional Code Retrieval Instead of Knowledge Graphs

### Context

ADR-009 and ADR-010 connected two graphify graphs: one of the project and one of the user's notes. In practice, most graph calls were the orientation calls that the prompts required as a first step, and use dropped sharply after the first months. The graph needed a separate build, was often stale, and its server loaded Python code with the project as working directory.

### Decision

- Remove the graphify server, the personal-knowledge-base integration, their skills, tool grants and state fields.
- Support the separate plugin [agentic-retrieval](../guides/using-retrieval.md) when the user has installed it. Riko, Senku and Lawliet may search. They may not build indexes.
- No agent has to start with retrieval. Results are leads, and grep remains the way to find callers and to prove absence.

### Rationale

1. A required first call produces usage, not value.
2. Agents don't build indexes. A build writes to the project, can take minutes and may download a model, so the user starts it once. Agents check `index_status` and use grep while there is no index.
3. A bundled server or a hard dependency would make Agent Flow fail where retrieval isn't installed.

### Consequences

- **Positive**: fewer tools and instructions in every agent
- **Negative**: one manual step. Without an index, an installed retrieval plugin has no effect on agents
- **Negative**: no structural queries such as shortest path. Planning finds dependents with grep for each changed symbol
- **Negative**: the index describes the session's directory, so it isn't offered for runs in another worktree

### Alternatives considered

1. **Bundle the retrieval server**: rejected, because it needs `uv` and may download a model
2. **Keep the graph as an option**: rejected, because of its low use and the cost of keeping prompts and scripts for it

## ADR-018: Swarm Exploration Until Nothing New Is Found

### Context

A single explorer is enough for a known target, but audits and wide changes kept turning up new findings whenever someone looked again. Running explorers in parallel by hand left open when to stop, and unchecked claims went straight into plans.

### Decision

- A second workflow, `workflows/explore-converge.js`, runs one Riko per area, lets another Riko try to refute each key finding, and repeats until a complete round confirms nothing new or the round cap is reached.
- `/orchestrate` chooses it by the kind of task. It isn't the default, and there is no option for it.
- Implementation stays with one agent.

### Rationale

1. "Nothing new in a complete round" is a stop rule that a script can enforce. A lost agent or a cut list means that the round wasn't complete.
2. A finding that only its author has checked is a claim. Contradicting, missing or unclear answers leave it unconfirmed.
3. It uses workflows, because agent teams are still experimental and off by default.

### Consequences

- **Positive**: audits end with checked findings and say honestly whether they converged
- **Negative**: up to 36 agents, so small tasks must not use it
- **Negative**: explorers and challengers are the same agent type, so they can share a blind spot

### Alternatives considered

1. **A swarm for every task**: rejected, because most tasks have one known target
2. **Parallel implementers**: rejected for now. Edits to shared files need an owner per file, and the review works on one combined diff

## ADR-019: Fresh Re-Review Before a Run Is Complete

### Context

Every round already used new reviewers, but a fix round shows them only the fix and tells them not to raise findings on other code. A problem that the first round missed was rarely found later, and a clean first round ended the run after one read of the change. A reviewer that has found something tends to assume that it is everything, and a second look by someone else often finds more.

### Decision

- When a round leaves nothing open and the evidence is complete, the workflow runs fresh passes before it ends `complete`: Lawliet and each lens, as new agents, read the whole diff. `standard` needs 1 clean pass, `thorough` 2 in a row, `fast` none.
- The reviewers aren't told earlier findings, rejections or that a review passed, and each gets its own of five angles, which change from pass to pass.
- Every ERROR or WARNING of a pass goes to the vote. A kept finding goes to a fix round and starts the count again. It never earns the automatic extra round.
- A reviewer that is lost or invalid after one more attempt is no clean pass: the run ends `unverified` with the gap `no_fresh_review`. No evidence is not a pass.
- Tests, types, lint and build aren't run again, and Codex takes no part. Fix-round caps are unchanged; the passes have their own bound (at most 3 passes in `standard` and 8 in `thorough`).
- The result reports what each reviewer raised and kept, what only the panel raised, how many agents ran, and what each pass added.

### Rationale

1. Reading the whole change without knowing what others found is the closest thing to a second opinion that the script can enforce.
2. The script can't tell whether a new finding is the same as one that was rejected before, so a wrong match would hide a real problem. The vote decides again.
3. A pass that finds something is a real signal, so it resets the count, but the fix-round caps still end the run.

### Consequences

- **Positive**: `complete` means that someone read the change as a whole after the last fix
- **Negative**: more agents: a clean `standard` run takes 16 instead of 10, a clean `thorough` run 22, and the maximum is 145 in `thorough` (159 with the extra round)
- **Negative**: new reviewers of the same model can still share a blind spot. A clean pass is evidence of a second look, not a proof
- **Negative**: "assume there is a bug" can raise false alarms. The vote filters them, and `raised` against `kept` shows how many

### Alternatives considered

1. **Carrying earlier findings over by `file:line`**: rejected, because the line moves with every fix and a wrong match drops a real finding
2. **Telling the reviewers what is known**: rejected, because they would anchor on it and find the same things
3. **Running the tests again in a pass**: rejected, because the reviewed files are unchanged and the result would be the same
4. **Codex in a pass**: rejected, because each call sends the code out again and Codex already reviews every normal round
5. **A pass while evidence is missing**: rejected, because Loid can't repair it and the relaunch reviews everything again anyway

## Related documentation

- [Architecture Overview](overview.md)
- [Evidence-Based Verification](../concepts/evidence-based-verification.md)
- [Agent Specialization](../concepts/agent-specialization.md)
