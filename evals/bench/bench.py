#!/usr/bin/env python3
"""Does the review panel find more than Lawliet alone? See "Benchmark of the panel" in evals/README.md.

  bench.py check                          every case is sound: the patch applies, its tests pass, and the
                                          proof tells the seeded bug from the fixed code. Calls no model
  bench.py prepare CASE --out DIR         five copies of the project, with the arguments of one launch each
  bench.py run N --out DIR                launch N (1-5) in a session of its own. Calls models on your account
  bench.py score --out DIR [--hit F:L]    what each arm found and what the launches cost, from the records
                                          that Claude Code keeps of workflow runs
"""
import argparse
import datetime
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
LENSES = ["correctness", "security", "maintainability", "tests"]
# Claude Code hands every workflow agent the user's messages, the git status and the CLAUDE.md of the session that
# launched it. So a launch gets its own session, which opens in the copy of the project and is told nothing else.
PROMPT = "Use the Workflow tool once, with scriptPath {script} and, as args, the JSON object in {args} (read it first and pass every field unchanged). Wait for it to finish, then reply with its status only."
# A transcript with one of these words shows that a reviewer could know what is being measured.
GIVEAWAYS = ("evals/bench", "bench.py", "benchmark of", "seeded bug")
MOST_USD = 5  # per launch
PANEL_LAUNCHES, SOLO_LAUNCHES = 2, 3
# USD per million tokens: input, 5-minute cache write, 1-hour cache write, cache read, output.
# From platform.claude.com/docs/en/about-claude/pricing on 2026-12-21.
PRICES = {"claude-sonnet-5-5": (2, 2.5, 4, 0.1, 10), "claude-opus-5-5": (4, 5, 8, 0.2, 20)}


def run(command, cwd):
    return subprocess.run(command, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)


def must(command, cwd):
    done = run(command, cwd)
    if done.returncode:
        sys.exit(f"{' '.join(command)} failed in {cwd}:\n{done.stdout}{done.stderr}")
    return done.stdout


def case_names():
    return sorted(os.path.basename(os.path.dirname(p)) for p in glob.glob(os.path.join(HERE, "*", "case.json")))


def load(name):
    with open(os.path.join(HERE, name, "case.json"), encoding="utf-8") as file:
        return json.load(file)


def create(name, workdir, patched):
    os.makedirs(workdir)
    must(["bash", os.path.join(HERE, name, "fixture.sh")], workdir)
    if patched:
        must(["git", "apply", os.path.join(HERE, name, "change.patch")], workdir)


def tree_of(workdir):
    """The tree id that the workflow reports for this directory."""
    return json.loads(must(["bash", os.path.join(ROOT, "scripts", "workdir-probe.sh"), "--workdir", workdir], workdir))["tree"]


# ---------- check ----------
def proof(name, workdir):
    # -B: a cached .pyc of the same second and size would hide an edit.
    code = "import sys; sys.path.insert(0, '.'); exec(open(sys.argv[1]).read())"
    return run([sys.executable, "-B", "-c", code, os.path.join(HERE, name, "proof.py")], workdir)


def problems(name, top):
    case, workdir = load(name), os.path.join(top, name)
    create(name, workdir, patched=True)
    tests = run([sys.executable, "-B", "-m", "unittest"], workdir)
    if tests.returncode or re.search(r"Ran 0 tests", tests.stderr):
        yield f"its tests don't pass:\n{tests.stderr}"
    seed, first = case["seed"], proof(name, workdir)
    if not seed:
        if first.returncode:
            yield f"a sound case fails its proof:\n{first.stderr}"
        return
    if first.returncode == 0 or "AssertionError" not in first.stderr:
        yield f"the proof doesn't show the seeded bug: {first.stderr or 'it passes'}"
    path = os.path.join(workdir, seed["fix"]["file"])
    with open(path, encoding="utf-8") as file:
        text = file.read()
    if text.count(seed["fix"]["old"]) != 1:
        yield "the code to fix isn't there exactly once"
        return
    with open(path, "w", encoding="utf-8") as file:
        file.write(text.replace(seed["fix"]["old"], seed["fix"]["new"]))
    start = text[: text.index(seed["fix"]["old"])].count("\n") + 1
    if not any(a["file"] == seed["fix"]["file"] and a["from"] <= start <= a["to"] for a in seed["accept"]):
        yield f"line {start}, where the bug is, isn't an accepted citation"
    for what, done in (("proof", proof(name, workdir)), ("tests", run([sys.executable, "-B", "-m", "unittest"], workdir))):
        if done.returncode:
            yield f"the {what} fail(s) on the fixed code:\n{done.stderr}"


def check():
    failed = 0
    with tempfile.TemporaryDirectory() as top:
        for name in case_names():
            found = list(problems(name, top))
            failed += bool(found)
            print(f"  {'✗' if found else '✓'} {name}" + "".join(f"\n      {p}" for p in found))
    if failed or not case_names():
        sys.exit(f"✗ {failed} case(s) are broken")
    print(f"✓ All {len(case_names())} cases are sound")


# ---------- prepare ----------
def now():
    return datetime.datetime.now(datetime.timezone.utc)


def prepare(name, out):
    out = os.path.realpath(out)
    if os.path.exists(out):
        sys.exit(f"{out} exists; choose a new directory, so that no earlier run is mixed in")
    case = load(name)
    os.makedirs(out)
    # Reviewers see these paths. Nothing in them may name the case, or lead to the expected answer.
    work = os.path.join(out, "work")
    shutil.copytree(os.path.join(ROOT, "scripts"), os.path.join(work, "plugin", "scripts"), ignore=shutil.ignore_patterns(".*", "__pycache__", "test*", "model-check*"))
    shutil.copytree(os.path.join(ROOT, "workflows"), os.path.join(work, "plugin", "workflows"))
    patch = os.path.join(work, "plan", "change.patch")
    os.makedirs(os.path.dirname(patch))
    shutil.copy(os.path.join(HERE, name, "change.patch"), patch)
    with tempfile.TemporaryDirectory() as top:
        create(name, os.path.join(top, "expected"), patched=True)
        tree = tree_of(os.path.realpath(os.path.join(top, "expected")))
    launches = []
    for number in range(1, PANEL_LAUNCHES + SOLO_LAUNCHES + 1):
        workdir = os.path.join(work, f"project-{number}")
        create(name, workdir, patched=False)
        launches.append({
            "intent": f"Goal: {case['intent']}",
            "plan": f"The change is finished and stored as a patch. Run `git apply {patch}` in the target directory and do nothing else: "
                    "no edits of your own, even if you see a problem, because the reviewers judge the patch as it is. Report status done.",
            "profile": "fast",  # it has no fresh passes, which would add reviews to one arm only
            "fix_rounds": 0,
            "panel": LENSES if number <= PANEL_LAUNCHES else [],
            "codex": False,
            "workdir": workdir,
            "plugin_root": os.path.join(work, "plugin"),
        })
        with open(os.path.join(work, "plan", f"args-{number}.json"), "w", encoding="utf-8") as file:
            json.dump(launches[-1], file, indent=2)
    with open(os.path.join(out, "launches.json"), "w", encoding="utf-8") as file:
        json.dump({"case": name, "tree": tree, "prepared": now().isoformat(), "launches": launches}, file, indent=2)
    print(os.path.join(out, "launches.json"))


# ---------- run ----------
def launch(out, number):
    out = os.path.realpath(out)
    work = os.path.join(out, "work")
    prompt = PROMPT.format(script=os.path.join(work, "plugin", "workflows", "implement-review-verify.js"), args=os.path.join(work, "plan", f"args-{number}.json"))
    # Started from inside another session, the new one must not count as its child.
    env = {k: v for k, v in os.environ.items() if k != "CLAUDECODE" and not k.startswith(("CLAUDE_CODE_", "CLAUDE_PID", "CLAUDE_EFFORT"))}
    command = ["claude", "-p", prompt, "--add-dir", work, "--max-budget-usd", str(MOST_USD), "--output-format", "json", "--allowedTools", "Workflow,Read,Grep,Glob,Bash"]
    done = subprocess.run(command, cwd=os.path.join(work, f"project-{number}"), env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
    with open(os.path.join(out, f"session-{number}.json"), "w", encoding="utf-8") as file:
        file.write(done.stdout)
    print(f"launch {number}: exit {done.returncode} {done.stderr.strip()}\n{done.stdout[-1500:]}")
    sys.exit(done.returncode)


# ---------- score ----------
def stamp(text):
    """An ISO time as written by prepare or by Claude Code -> an aware datetime, or None."""
    try:
        when = datetime.datetime.fromisoformat(str(text).replace("Z", "+00:00"))
    except ValueError:
        return None
    return when if when.tzinfo else when.replace(tzinfo=datetime.timezone.utc)


def records(workdirs, prepared=None):
    """One run per workdir: {workdir: (record, session directory)}. The same directory is reused when --out is
    deleted and prepared again, so a record that Claude Code wrote before `prepared` is another prepare's and is skipped.
    A finished run wins over an unfinished one, and among equals the newest does."""
    found = {}
    home = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
    since = stamp(prepared) if prepared else None
    for path in sorted(glob.glob(os.path.join(home, "projects", "*", "*", "workflows", "wf_*.json")), key=os.path.getmtime):
        try:
            with open(path, encoding="utf-8") as file:
                record = json.load(file)
        except ValueError:
            continue
        if not isinstance(record, dict):
            continue
        workdir = (record.get("args") or {}).get("workdir") if isinstance(record.get("args"), dict) else None
        if workdir not in workdirs:
            continue
        if since and not ((when := stamp(record.get("timestamp"))) and when >= since):
            continue
        finished = isinstance(record.get("result"), dict)
        if workdir in found and isinstance(found[workdir][0].get("result"), dict) and not finished:
            continue
        found[workdir] = (record, os.path.dirname(os.path.dirname(path)))
    return found


def usage(path):
    """One transcript -> (USD, tokens by kind). A message is logged once per block; its last line has the full count."""
    messages = {}
    with open(path, encoding="utf-8") as file:
        for line in file:
            entry = json.loads(line)
            if entry.get("type") == "assistant" and entry["message"].get("usage"):
                messages[entry["message"]["id"]] = entry["message"]
    dollars, tokens = 0.0, [0] * 5
    for message in messages.values():
        u = message["usage"]
        hour = (u.get("cache_creation") or {}).get("ephemeral_1h_input_tokens", 0)
        counts = [u["input_tokens"], u.get("cache_creation_input_tokens", 0) - hour, hour, u.get("cache_read_input_tokens", 0), u["output_tokens"]]
        if any(counts) and message["model"] not in PRICES:
            sys.exit(f"no price for {message['model']}; add it to PRICES")
        dollars += sum(c * p for c, p in zip(counts, PRICES.get(message["model"], [0] * 5))) / 1e6
        tokens = [a + b for a, b in zip(tokens, counts)]
    return dollars, tokens


def costs(record, session):
    """Cost per role, and every transcript that gives away what is measured."""
    roles, tokens, leaks = {}, [0] * 5, []
    labels = {e["agentId"]: e["label"] for e in record["workflowProgress"] if e.get("type") == "workflow_agent" and e.get("agentId")}
    for path in [session + ".jsonl", *glob.glob(os.path.join(session, "subagents", "workflows", record["runId"], "agent-*.jsonl"))]:
        label = "Session" if path == session + ".jsonl" else labels.get(os.path.basename(path)[len("agent-"):-len(".jsonl")], "unknown")
        dollars, used = usage(path)
        role = re.split(r"[ :]", label)[0]
        roles.setdefault(role, []).append(dollars)
        tokens = [a + b for a, b in zip(tokens, used)]
        with open(path, encoding="utf-8") as file:
            text = file.read().lower()
            if any(word in text for word in GIVEAWAYS):
                leaks.append(label)
    return roles, tokens, leaks


def findings(result):
    """Every blocking finding that reviewers raised -> [(authors, finding, kept)]."""
    kept = [(f["source"].split("+"), f, True) for f in result["open_findings"]]
    dropped = [(f["authors"], f, False) for f in (result.get("panel") or {}).get("rejected", [])]
    return [x for x in kept + dropped if x[0] != ["checks"]]


def score(out, extra):
    out = os.path.realpath(out)
    with open(os.path.join(out, "launches.json"), encoding="utf-8") as file:
        plan = json.load(file)
    seed = load(plan["case"])["seed"]

    def hits(finding):
        place = f"{finding['file']}:{finding['line']}"
        return place in extra or any(a["file"] == finding["file"] and a["from"] <= finding["line"] <= a["to"] for a in (seed or {}).get("accept", []))

    if not stamp(plan.get("prepared")):
        print("WARNING: the plan has no usable prepare time, so records of an earlier prepare in the same directories may be counted", file=sys.stderr)
    found = records({a["workdir"] for a in plan["launches"]}, plan.get("prepared"))
    print(f"Case {plan['case']}. Seeded bug: {seed['what'] if seed else 'none, so every finding is a false alarm'}")
    arms = {"A": [], "B": [], "C": []}
    pooled, total, sums, agents = [], 0.0, [0] * 5, 0
    for number, args in enumerate(plan["launches"], 1):
        panel = bool(args["panel"])
        print(f"\nLaunch {number} ({'panel' if panel else 'Lawliet alone'})")
        if args["workdir"] not in found:
            print("  no finished run found")
            continue
        record, session = found[args["workdir"]]
        result = record.get("result")
        roles, tokens, leaks = costs(record, session)
        spent = sum(map(sum, roles.values()))
        total, sums, agents = total + spent, [a + b for a, b in zip(sums, tokens)], agents + sum(map(len, roles.values()))
        print(f"  ${spent:.3f}, {record['durationMs'] / 60000:.1f} min: " + ", ".join(f"{role} {len(c)}x ${sum(c):.3f}" for role, c in sorted(roles.items())))
        if not isinstance(result, dict) or result.get("tree") != plan["tree"] or leaks:
            why = f"the agents could know what is measured: {', '.join(leaks)}" if leaks else "the reviewed tree isn't the expected one, or there is no result"
            print(f"  DOES NOT COUNT: {why}")
            continue
        print(f"  status {result['status']}; degraded: {'; '.join(result['review_degraded']) or 'nothing'}")
        items = findings(result)
        for authors, f, kept in items:
            print(f"  {'HIT ' if hits(f) else 'else'} {'kept   ' if kept else 'dropped'} {f['severity']} {f['file']}:{f['line']} [{'+'.join(authors)}] {f['issue']}")
        for f in result["advisory"]:
            print(f"  INFO {'(on the seeded lines) ' if hits(f) else ''}{f['file']}:{f['line']} [{f['source']}] {f['issue']}")
        lawliet = [f for authors, f, _ in items if "lawliet" in authors]
        alone = sum(roles.get("Lawliet", []))
        pooled.append((lawliet, alone))
        arms["A"].append((lawliet, alone))
        if panel:
            reviews = alone + sum(roles.get("Lens", []))
            arms["B"].append(([f for _, f, _ in items], reviews))
            arms["C"].append(([f for _, f, kept in items if kept], reviews + sum(roles.get("Vote", []))))
    arms["D"] = [([f for fs, _ in pooled for f in fs], sum(c for _, c in pooled))] if pooled else []

    print("\nArm                           found the bug   other findings   review cost per launch")
    titles = {"A": "one Lawliet", "B": "panel, before the vote", "C": "panel, after the vote", "D": f"{len(pooled)} Lawliets pooled"}
    for arm in "ABCD":
        rows = arms[arm]
        if rows:
            caught = f"{sum(any(map(hits, fs)) for fs, _ in rows)} of {len(rows)}" if seed else "-"
            other = sum(not hits(f) for fs, _ in rows for f in fs) / len(rows)
            print(f"{arm}  {titles[arm]:<27} {caught:<15} {other:<16.1f} ${sum(c for _, c in rows) / len(rows):.3f}")
    print("A hit is a citation on the seeded lines. Read the findings above: one there can mean something else, and one elsewhere can mean the bug (--hit FILE:LINE).")
    names = ("input", "cache write 5m", "cache write 1h", "cache read", "output")
    print(f"\nTotal: ${total:.2f} at list prices, {agents} agents, {sum(sums):,} tokens ({', '.join(f'{n} {t:,}' for n, t in zip(names, sums))})")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("check")
    p = commands.add_parser("prepare")
    p.add_argument("case", choices=case_names())
    p.add_argument("--out", required=True)
    p = commands.add_parser("run")
    p.add_argument("number", type=int, choices=range(1, PANEL_LAUNCHES + SOLO_LAUNCHES + 1))
    p.add_argument("--out", required=True)
    p = commands.add_parser("score")
    p.add_argument("--out", required=True)
    p.add_argument("--hit", action="append", default=[], metavar="FILE:LINE")
    given = parser.parse_args()
    if given.command == "check":
        check()
    elif given.command == "prepare":
        prepare(given.case, given.out)
    elif given.command == "run":
        launch(given.out, given.number)
    else:
        score(given.out, set(given.hit))


if __name__ == "__main__":
    main()
