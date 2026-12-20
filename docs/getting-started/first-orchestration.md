# Your First Orchestration

In this walkthrough, `/orchestrate` builds a small Python module with tests in an empty directory. It takes a few minutes and uses tokens.

## Before you start

- [Agent Flow is installed](installation.md)
- Python 3.9 or newer
- `pytest` (`python3 -m pip install pytest`, or `uv tool install pytest`)

## Create a workspace

```bash
mkdir fib-demo && cd fib-demo
git init
claude
```

`git init` matters. Without a Git repository there is no diff to review, and the checks can't be tied to the files that were reviewed.

## Run it

```
/orchestrate Create a Python fibonacci.py module with an iterative fib(n) function and a pytest test file in tests/ that covers fib(0), fib(1), fib(10), and a negative-input ValueError case.
```

## What you will see

1. **Intent and profile.** The orchestrator restates the goal and constraints and names the profile. A task this small may run as `fast`, which skips exploration, planning and the review panel.
2. **Riko and Senku**, unless the profile skips them. Riko reports that the directory is empty, and Senku writes a short plan.
3. **The workflow.** Claude Code may ask you to approve it. Loid writes `fibonacci.py` and `tests/test_fibonacci.py`. Then Lawliet reviews the change while Alphonse runs the tests. `/workflows` shows the agents at work.
4. **Fix rounds**, if a reviewer finds a problem or a test fails. This is normal. When nothing is open, a `standard` run adds a fresh re-review: new reviewers read the whole change once more, and the run is complete only if they find nothing new.
5. **The report.** It lists what changed, the test command with its result, and any caveats. The project has no linter, type checker or build, and that is fine: a check the project doesn't have isn't required.

A verified run ends with:

```
<orchestration-complete>TASK VERIFIED</orchestration-complete>
```

## Check it yourself

```bash
python3 -m pytest -v
```

## If something goes wrong

| What you see | Cause and fix |
|---|---|
| "Implemented, not verified" | Usually pytest isn't installed where Claude runs, or the tests couldn't find the module. The report names the command. Fix that, then ask Claude to verify the change |
| "Not done", with open findings | The fix rounds are used up. Read the findings and decide |
| Claude asks how to go on after you declined the workflow | The implementation runs inside that workflow. Approve it, or say what you want instead |
| The session was interrupted | Run `/orchestrate` again. The unfinished state is moved aside, and files already written stay |

## Next steps

- [Using Orchestrate](../guides/using-orchestrate.md): profiles, results, the review panel
- [Using Deep-Dive](../guides/using-deep-dive.md): for a real repository
