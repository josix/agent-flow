# Parallel Safety

Agents may run at the same time when none of them changes what another one reads, and none needs another's result. `/orchestrate` uses this for exploration and for review plus verification. Implementation is always one agent at a time.

## What runs in parallel

| Where | Agents | Why it is safe |
|---|---|---|
| `/deep-dive` | Up to 12 Rikos | Each explores its own aspect and writes its own report file |
| `/orchestrate` Phase 1 | Several Rikos, for independent questions | They only read |
| `/orchestrate` Phases 4 and 5 | Lawliet, the panel, Alphonse and, if enabled, Codex | None of them edits source files |

The panel's votes come after the reviews, because they need the findings.

## What keeps it safe

- **One diff for everyone.** The probe writes the diff to a file before the reviews start, and all reviewers read that file. Nobody reviews a moving target.
- **A fingerprint around the checks.** Lawliet and Alphonse record a hash of the reviewed files before and after their checks. If a file changed in between, the result doesn't count.
- **Old code comes from an archive.** To see whether a failure existed before the change, an agent extracts the earlier version to a temporary directory. Stashing or switching branches would change the files under the other agents.
- **The Stop hook waits.** It doesn't run tests while a workflow, subagent or teammate is still working, because the tree may be half edited.

Alphonse's tests and build do write files, such as coverage or build output. They aren't under review, so they cause a caveat and don't invalidate a result.

## What must not run in parallel

- **Planning and implementation.** Loid needs the plan.
- **Two agents that edit the same files.** The later write wins, and the earlier one is lost without an error.
- **Steps with a fixed order**, such as database migrations.
- **Processes that need the same resource**, such as a port, a lock or a test database.

## Before you add a parallel step

1. Does either one need the other's output?
2. Can both write to the same file or state?
3. Do they compete for a port, a lock or a service?
4. Does it matter which one finishes first?

Run them one after the other if any answer is yes.

## Related documentation

- [Evidence-Based Verification](evidence-based-verification.md): what the fingerprints prove
- [Data Flows](../architecture/data-flows.md): the order of a run
