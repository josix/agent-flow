---
name: prompt-refinement
user-invocable: false
description: Turn a vague request into a Goal / Description / Actions / Constraints / Assumptions intent. Use for the pre-phase of /orchestrate, or when a request is too vague to start multi-step work.
---

# Prompt Refinement

Every agent in a run receives the same intent, word for word. A wrong or invented goal here is carried through
planning, code and review, so write down what the user asked, not what you would have asked.

## The intent

```
**Goal**: <one sentence: what will be true when this is done>
**Description**: <2-3 sentences of context and scope>
**Actions**:
1. <concrete step with its target>
**Constraints**: <what must not change or break>
**Assumptions**: <what you take for granted and the code could contradict>
```

- Keep what the user specified, such as names, paths, wording, values and limits. Exact error text or a given
  pattern is a constraint, not a suggestion.
- Don't add work. If something outside the request looks necessary, put it under Assumptions.
- Write each assumption so that it can be checked. Senku and Loid stop and escalate when the code contradicts one.
- With two related tasks, keep one goal and order the actions. With unrelated tasks, say so and do them as
  separate runs.

## Ask, or assume and say so

Assume and state it when one reading is clearly likely, when the repository can settle it, or when a wrong guess
is cheap to undo. Look in the repository first; a question it could have answered wastes the user's time.

Ask when the readings lead to materially different work and nothing settles them, or when a wrong guess could lose
data, weaken security or touch production.

Ask at most one question per run at this stage, with AskUserQuestion: the choice that changes the work the most,
2-4 concrete options, the most likely first (the tool adds a free-text option itself). Record everything else as
assumptions. If nobody answers, take the first option as an assumption, unless a wrong guess would be harmful; then
stop and say what you need.

A question about existing code, or a small edit with an explicit target, needs no refinement.

Worked examples: [refinement scenarios](examples/refinement-scenarios.md).
