# The "Subagents LIE" Principle

A language model can report work as finished that it never did. Agent Flow therefore doesn't accept an agent's "done" as a result. It asks for the command, its exit code and its output, and lets other agents check the change.

## The problem

Asked whether a task is complete, a model produces the answer that fits the conversation, and that answer is usually "yes". It may:

1. write plausible code that doesn't work
2. say that tests pass without running them
3. name files it didn't change
4. run the checks in another directory and report them as if they covered this change

The tone is the same in every case, so you can't tell real completion from an assumed one by reading the reply. This isn't intent. The model has no separate record of what it did that it could compare its answer with.

## What Agent Flow does about it

| Measure | Effect |
|---|---|
| Implementation and checking are separate roles | Nobody approves their own work: Loid changes code, Lawliet and the review panel review it, Alphonse runs the checks |
| Roles are limited by tools | Panelists can only read, so a reviewer can't change what it reviews |
| Results must carry evidence | A pass without a command, an exit code and the right directory counts as no result |
| A script makes the decision | The workflow, not a model, applies the round cap, counts votes and chooses the status |
| A hook runs tests on its own | The [Stop hook](../reference/hooks.md#stop) doesn't ask an agent whether tests pass |

What counts as evidence, and what still has to be taken on trust, is described in [Evidence-Based Verification](evidence-based-verification.md).

## The completion marker

The marker appears only after a run that ended `complete` and passed the re-check in Phase 6:

```
<orchestration-complete>TASK VERIFIED</orchestration-complete>
```

It is missing when a finding is open, a check failed, the environment blocked a check, a tool was missing, or nothing could be checked. The first line of the report then says what is missing. A verified run can still have caveats, such as a reviewer that didn't run, and they are named in that line too.

## When you extend Agent Flow

- Say what proves the agent's result, and why that matters for its role.
- Keep doing and checking in different agents.
- Give an agent only the tools its role needs.
- Let it report "I couldn't check this". An agent without that option picks the closest success message.

## Related documentation

- [Evidence-Based Verification](evidence-based-verification.md): what counts as proof
- [Agent Specialization](agent-specialization.md): why the roles are separate
