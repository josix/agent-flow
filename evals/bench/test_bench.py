#!/usr/bin/env python3
"""bench.py without a model: score on synthetic records, and check on a broken case."""
import contextlib
import datetime
import io
import json
import os
import shutil
import sys
import tempfile
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import bench  # noqa: E402

CASE = "volume-discount"  # its seed is accepted on test_prices.py lines 21-22
TREE = "t" * 40
PREPARED = datetime.datetime(2026, 12, 21, 12, 0, tzinfo=datetime.timezone.utc)


def at(minutes):
    return (PREPARED + datetime.timedelta(minutes=minutes)).isoformat().replace("+00:00", "Z")


def finding(file, line, source="lawliet", **more):
    return {"source": source, "severity": "error", "file": file, "line": line, "issue": "x", **more}


def result(open_findings=(), rejected=(), tree=TREE):
    return {"tree": tree, "status": "done", "review_degraded": [], "open_findings": list(open_findings), "advisory": [],
            "panel": {"rejected": [{"authors": a, **finding(f, l, "")} for a, f, l in rejected]}}


class Home:
    """A Claude config directory with workflow records and transcripts in it."""

    def __init__(self, top):
        self.top, self.count = os.path.join(top, "home"), 0
        self.clock = 1_000_000_000

    def add(self, workdir, when, outcome, spend=None):
        """spend: {label: USD} per agent. The model costs $2 per million input tokens."""
        self.count += 1
        run, session = f"wf_{self.count}", os.path.join(self.top, "projects", "p", f"s{self.count}")
        agents = os.path.join(session, "subagents", "workflows", run)
        os.makedirs(agents)
        os.makedirs(os.path.join(session, "workflows"))
        with open(session + ".jsonl", "w", encoding="utf-8") as file:
            file.write("")
        progress = []
        for number, (label, dollars) in enumerate((spend or {}).items()):
            progress.append({"type": "workflow_agent", "agentId": f"a{number}", "label": label})
            usage = {"input_tokens": round(dollars / 2 * 1e6), "output_tokens": 0}
            with open(os.path.join(agents, f"agent-a{number}.jsonl"), "w", encoding="utf-8") as file:
                file.write(json.dumps({"type": "assistant", "message": {"id": "m", "model": "claude-sonnet-5-5", "usage": usage}}) + "\n")
        path = os.path.join(session, "workflows", f"{run}.json")
        with open(path, "w", encoding="utf-8") as file:
            json.dump({"runId": run, "timestamp": when, "durationMs": 60000, "args": {"workdir": workdir}, "workflowProgress": progress, "result": outcome}, file)
        self.clock += 10  # later adds are newer files
        os.utime(path, (self.clock, self.clock))
        return path


class ScoreTest(unittest.TestCase):
    def setUp(self):
        self.top = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.top)
        self.home = Home(self.top)
        self.out = os.path.join(self.top, "out")
        os.makedirs(self.out)
        panel = ["correctness", "security"]
        self.dirs = [os.path.join(self.top, f"project-{n}") for n in range(1, 6)]
        launches = [{"panel": panel if n <= 2 else [], "workdir": d} for n, d in enumerate(self.dirs, 1)]
        self.write_plan({"case": CASE, "tree": TREE, "prepared": PREPARED.isoformat(), "launches": launches})
        env = mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": self.home.top})
        env.start()
        self.addCleanup(env.stop)

    def write_plan(self, plan):
        with open(os.path.join(self.out, "launches.json"), "w", encoding="utf-8") as file:
            json.dump(plan, file)

    def score(self, *hits):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            bench.score(self.out, set(hits))
        return out.getvalue()

    def arm(self, text, letter):
        line = next(l for l in text.splitlines() if l.startswith(f"{letter}  "))
        return line

    def fill(self):
        d = self.dirs
        # 1: the panel; Lawliet looks elsewhere, a lens on the seeded lines is voted out
        self.home.add(d[0], at(1), result([finding("other.py", 9)], rejected=[(["security"], "test_prices.py", 22)]), {"Lawliet": 2, "Lens: security": 1, "Vote 1": 0.5})
        # 2: Lawliet and a lens agree on the seeded lines
        self.home.add(d[1], at(2), result([finding("test_prices.py", 21, "lawliet+correctness")]), {"Lawliet": 2, "Lens: correctness": 1, "Vote 1": 0.5})
        # 3: Lawliet alone, one line below the accepted range
        self.home.add(d[2], at(3), result([finding("test_prices.py", 23)]), {"Lawliet": 2})
        # 4: a run that reviewed another tree
        self.home.add(d[3], at(4), result([finding("test_prices.py", 21)], tree="x" * 40), {"Lawliet": 2})
        # 5: a record of an earlier prepare in the same directory
        self.home.add(d[4], at(-60), result([finding("test_prices.py", 21)]), {"Lawliet": 2})

    def test_hits_by_line_range_and_arms(self):
        self.fill()
        text = self.score()
        self.assertRegex(self.arm(text, "A"), r"1 of 3")
        self.assertRegex(self.arm(text, "B"), r"2 of 2")
        self.assertRegex(self.arm(text, "C"), r"1 of 2")  # the lens finding on line 22 was voted out
        self.assertRegex(self.arm(text, "D"), r"3 Lawliets pooled\s+1 of 1")
        self.assertIn("HIT  dropped error test_prices.py:22 [security]", text)
        self.assertIn("else kept    error test_prices.py:23 [lawliet]", text)

    def test_costs_per_arm(self):
        self.fill()
        text = self.score()
        self.assertTrue(self.arm(text, "A").endswith("$2.000"), self.arm(text, "A"))
        self.assertTrue(self.arm(text, "B").endswith("$3.000"), self.arm(text, "B"))
        self.assertTrue(self.arm(text, "C").endswith("$3.500"), self.arm(text, "C"))

    def test_a_further_hit_counts(self):
        self.fill()
        text = self.score("other.py:9")
        self.assertRegex(self.arm(text, "A"), r"2 of 3")
        self.assertRegex(self.arm(text, "C"), r"2 of 2")

    def test_a_voided_launch_does_not_count(self):
        self.fill()
        text = self.score()
        section = text.split("Launch 4")[1].split("Launch 5")[0]
        self.assertIn("DOES NOT COUNT", section)
        self.assertNotIn("HIT", section)

    def test_a_stale_record_is_not_scored(self):
        self.fill()
        section = self.score().split("Launch 5")[1]
        self.assertIn("no finished run found", section)
        self.assertNotIn("HIT", section)

    def test_a_plan_without_a_prepare_time_takes_every_record(self):
        self.fill()
        with open(os.path.join(self.out, "launches.json"), encoding="utf-8") as file:
            plan = json.load(file)
        del plan["prepared"]
        self.write_plan(plan)
        self.assertNotIn("no finished run found", self.score().split("Launch 5")[1])

    def test_a_finished_record_wins_over_a_later_unfinished_one(self):
        self.fill()
        self.home.add(self.dirs[2], at(30), None, {"Lawliet": 0.2})
        section = self.score().split("Launch 3")[1].split("Launch 4")[0]
        self.assertIn("status done", section)
        self.assertNotIn("no finished run", section)

    def test_the_newest_finished_record_wins(self):
        newer = self.home.add(self.dirs[0], at(5), result([finding("test_prices.py", 21)]), {"Lawliet": 1})
        older = self.home.add(self.dirs[0], at(1), result([]), {"Lawliet": 1})
        os.utime(older, (1, 1))
        found = bench.records({self.dirs[0]}, PREPARED.isoformat())
        self.assertEqual(found[self.dirs[0]][0]["runId"], os.path.basename(newer)[:-len(".json")])

    def test_records_since_the_prepare(self):
        stale = self.home.add(self.dirs[0], at(-1), result([]), {"Lawliet": 1})
        self.assertEqual(bench.records({self.dirs[0]}, PREPARED.isoformat()), {})
        self.assertEqual(list(bench.records({self.dirs[0]}, at(-2))), [self.dirs[0]])
        self.assertTrue(os.path.exists(stale))
        self.home.add(self.dirs[1], "not a time", result([]), {"Lawliet": 1})
        self.assertEqual(bench.records({self.dirs[1]}, PREPARED.isoformat()), {})


class CheckTest(unittest.TestCase):
    def setUp(self):
        self.top = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.top)
        self.bench = os.path.join(self.top, "bench")
        shutil.copytree(os.path.join(HERE, CASE), os.path.join(self.bench, CASE))
        patched = mock.patch.object(bench, "HERE", self.bench)
        patched.start()
        self.addCleanup(patched.stop)

    def edit(self, change):
        path = os.path.join(self.bench, CASE, "case.json")
        with open(path, encoding="utf-8") as file:
            case = json.load(file)
        change(case)
        with open(path, "w", encoding="utf-8") as file:
            json.dump(case, file)

    def problems(self):
        with tempfile.TemporaryDirectory() as work:
            return list(bench.problems(CASE, work))

    def run_check(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            try:
                bench.check()
            except SystemExit as stop:
                return str(stop.code), out.getvalue()
        return "", out.getvalue()

    def test_a_sound_case_passes(self):
        self.assertEqual(self.problems(), [])
        self.assertEqual(self.run_check()[0], "")

    def test_a_citation_outside_the_accepted_lines_is_refused(self):
        self.edit(lambda c: c["seed"].update(accept=[{"file": "test_prices.py", "from": 1, "to": 2}]))
        self.assertTrue(any("isn't an accepted citation" in p for p in self.problems()))
        code, shown = self.run_check()
        self.assertIn("1 case(s) are broken", code)
        self.assertIn("✗ " + CASE, shown)

    def test_a_fix_that_is_not_in_the_code_is_refused(self):
        self.edit(lambda c: c["seed"]["fix"].update(old="no such text"))
        self.assertTrue(any("exactly once" in p for p in self.problems()))

    def test_a_fix_that_does_not_cure_the_proof_is_refused(self):
        self.edit(lambda c: c["seed"]["fix"].update(new=c["seed"]["fix"]["old"]))
        self.assertTrue(any("fail(s) on the fixed code" in p for p in self.problems()))

    def test_a_seeded_case_without_a_seed_fails_its_proof(self):
        self.edit(lambda c: c.update(seed=None))
        self.assertTrue(any("sound case fails its proof" in p for p in self.problems()))


class PrepareTest(unittest.TestCase):
    def test_prepare_writes_a_prepare_time_that_score_can_parse(self):
        top = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, top)
        out = os.path.join(top, "out")
        with contextlib.redirect_stdout(io.StringIO()):
            bench.prepare(CASE, out)
        with open(os.path.join(out, "launches.json"), encoding="utf-8") as file:
            plan = json.load(file)
        self.assertIsNotNone(bench.stamp(plan.get("prepared")))

    def test_score_warns_when_the_plan_has_no_prepare_time(self):
        top = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, top)
        with open(os.path.join(top, "launches.json"), "w", encoding="utf-8") as file:
            json.dump({"case": CASE, "tree": TREE, "launches": []}, file)
        err = io.StringIO()
        with mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": top}), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
            try:
                bench.score(top, set())
            except SystemExit:
                pass
        self.assertIn("no usable prepare time", err.getvalue())


if __name__ == "__main__":
    unittest.main()
