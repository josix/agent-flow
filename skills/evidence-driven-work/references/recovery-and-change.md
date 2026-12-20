# Recovery and Change

Checklists for sections 2 and 3 of the skill. How to tell an environment block from a defect: [failure handling](../../verification-gates/references/failure-handling.md).

## Switch test

A new switch (flag, config toggle) passes when all hold:

1. It gates a rollout you will observe.
2. It has a safe default.
3. The path taken is logged for each unit of work.

It fails when it only lets someone bypass a safety check speculatively.

## Canary checklist

- Scope: the smallest unit that shows the effect.
- Gate: the follow-up is explicitly gated on the canary result.
- Rollback: written down before rollout.
- Cleanup: remove switches and temporary settings afterwards.

## Illustrations (de-identified)

- A batch-size limit was set from a guess; the upstream cap was twice as high and the guess left gain unused.
- A speculative bypass flag was dropped; a rollout flag with a logged path was kept.
