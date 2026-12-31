"""Run: python3 -m unittest discover -s tools/studio/tests"""
import contextlib
import copy
import io
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build_dashboard
import ship
import generate_agents
import log_event
import publish_place
import tasks as task_tool
from common import AGENTS, EVENTS, ROOT, TASKS, find_cycle, load

ENV = {"ROBLOX_API_KEY": "secret-key", "ROBLOX_PLACE_ID": "1111111", "ROBLOX_UNIVERSE_ID": "2222222"}


def quiet(call):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        result = call()
    return result, out.getvalue(), err.getvalue()


class Workspace(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        (self.root / "studio").mkdir()
        for name in (AGENTS, TASKS):
            shutil.copy(ROOT / name, self.root / name)
        (self.root / EVENTS).touch()


class Cycles(unittest.TestCase):
    def test_find_cycle(self):
        self.assertIsNone(find_cycle({"a": ["b", "c"], "b": ["c"], "c": []}))
        self.assertEqual(find_cycle({"x": ["a"], "a": ["b"], "b": ["a"]}), ["a", "b", "a"])
        self.assertEqual(find_cycle({"a": ["a"]}), ["a", "a"])


class Agents(Workspace):
    def broken(self, change):
        agents = copy.deepcopy(load(AGENTS)["agents"])
        change({a["id"]: a for a in agents}, agents)
        return "\n".join(generate_agents.validate(agents))

    def test_registry_is_valid_and_complete(self):
        agents = load(AGENTS)["agents"]
        self.assertEqual(generate_agents.validate(agents), [])
        self.assertEqual([a["id"] for a in agents], [f"RJ-{n:03d}" for n in range(1, 101)])

    def test_defects_are_found(self):
        def duplicate(by_id, agents): agents[1]["id"] = "RJ-001"
        def cycle(by_id, agents): by_id["RJ-001"]["dependsOn"] = ["RJ-005"]
        def reviewer_owns(by_id, agents): by_id["RJ-085"]["ownedPaths"] = ["src/physics/**"]
        def self_review(by_id, agents): by_id["RJ-010"]["reviews"] = ["RJ-010"]
        def qa_source(by_id, agents): by_id["RJ-074"]["ownedPaths"].append("src/physics/Aero.luau")
        def nobody(by_id, agents): by_id["RJ-084"]["reviews"] = []
        def copy_paste(by_id, agents): by_id["RJ-011"]["mission"] = by_id["RJ-010"]["mission"]
        cases = ((duplicate, "duplicate id"), (cycle, "dependency cycle"), (reviewer_owns, "reviewers own nothing"),
                 (reviewer_owns, "overlapping code"), (self_review, "names itself"), (qa_source, "read-only on source"),
                 (nobody, "no independent reviewer"), (copy_paste, "already used"))
        for change, expected in cases:
            with self.subTest(change.__name__):
                self.assertIn(expected, self.broken(change))

    def test_overlap(self):
        self.assertTrue(generate_agents.overlaps("src/a/**", "src/a/b/C.luau"))
        self.assertTrue(generate_agents.overlaps("tests/**", "tests/qa_x_*.spec.luau"))
        self.assertFalse(generate_agents.overlaps("src/a/**", "src/ab/**"))
        self.assertFalse(generate_agents.overlaps("src/a.luau", "src/a.luau.bak"))

    def test_generate_check_and_stale_files(self):
        self.assertTrue(generate_agents.run(self.root, check=True))
        self.assertEqual(generate_agents.run(self.root), [])
        self.assertEqual(generate_agents.run(self.root, check=True), [])
        folder = self.root / ".claude/agents"
        self.assertEqual(len(list(folder.glob("*.md"))), 100)
        for path in folder.glob("*.md"):
            head = path.read_text(encoding="utf-8").split("---\n")[1].splitlines()
            self.assertEqual([line.split(":")[0] for line in head[:3]], ["name", "description", "tools"])
            self.assertIn(head[3:], list(generate_agents.TIERS.values()))
            json.loads(head[1].split(":", 1)[1])  # quoted scalar that YAML reads as well
        stale, own = folder / "old-role.md", folder / "handwritten.md"
        stale.write_text(generate_agents.MARKER)
        own.write_text("mine")
        self.assertIn("old-role", "\n".join(generate_agents.run(self.root, check=True)))
        generate_agents.run(self.root)
        self.assertFalse(stale.exists())
        self.assertTrue(own.exists())


class Tasks(Workspace):
    def task(self, tid, **values):
        return {"id": tid, "phase": 0, "title": tid, "owner": "A", "reviewer": "B", "priority": 1, "dependsOn": [],
                "acceptance": ["x"], "status": "planned", "evidence": [], "blocker": None, "acceptedBy": None, **values}

    def check(self, *items):
        data = {"phases": [{"id": 0, "title": "p"}], "gates": [], "tasks": list(items)}
        return "\n".join(task_tool.validate(data, {"A": {}, "B": {}}, self.root))

    def test_project_graph_is_valid(self):
        data = load(TASKS)
        self.assertEqual(task_tool.validate(data, {a["id"] for a in load(AGENTS)["agents"]}), [])
        self.assertEqual({t["phase"] for t in data["tasks"]}, set(range(15)))
        self.assertEqual([g["id"] for g in data["gates"]], list(range(1, 11)))

    def test_defects_are_found(self):
        t, proof = self.task, ["studio/tasks.json"]
        cases = [([t("1", dependsOn=["2"]), t("2", dependsOn=["1"])], "dependency cycle"),
                 ([t("1", dependsOn=["9"])], "unknown dependencies"), ([t("1"), t("1")], "duplicate id"),
                 ([t("1", owner="Z")], "unknown owner"), ([t("1", reviewer="A")], "same role"),
                 ([t("1", status="done")], "unknown status"), ([t("1", status="in_review")], "needs evidence"),
                 ([t("1", status="in_review", evidence=["nope.txt"])], "evidence not found"),
                 ([t("1", status="accepted", acceptedBy="B")], "needs evidence"),
                 ([t("1", status="accepted", evidence=proof)], "acceptedBy"),
                 ([t("1", status="accepted", evidence=proof, acceptedBy="A")], "acceptedBy"),
                 ([t("1", status="accepted", evidence=proof, acceptedBy="B", dependsOn=["2"]), t("2")], "although 2"),
                 ([t("1", status="blocked")], "blocker"), ([t("1", status="ready", dependsOn=["2"]), t("2")], "waits for")]
        for items, expected in cases:
            with self.subTest(expected):
                self.assertIn(expected, self.check(*items))
        self.assertEqual(self.check(t("1", status="accepted", evidence=proof, acceptedBy="B")), "")

    def test_ready_queue_order(self):
        t = self.task
        items = [t("a", status="ready", priority=2), t("b", status="ready"), t("c", status="ready"),
                 t("d", dependsOn=["c"]), t("e", dependsOn=["d"]), t("f", dependsOn=["b"])]
        self.assertEqual([x["id"] for x in task_tool.ready_queue(items)], ["c", "b", "a"])
        self.assertEqual(task_tool.unlocks(items)["c"], 2)


class Events(Workspace):
    def test_append_and_reject(self):
        good = {"time": "2026-01-31T12:00:00Z", "agent": "x", "roles": ["RJ-001"], "task": "T-00-01", "event": "started", "note": "ü"}
        self.assertEqual(log_event.append(good, self.root), [])
        self.assertEqual(log_event.append({**good, "task": None}, self.root), [])
        for change in ({"time": "2026-01-31T12:00:00"}, {"roles": []}, {"roles": ["RJ-999"]}, {"task": "T-99-99"}, {"event": "won"}, {"agent": " "}):
            self.assertTrue(log_event.append({**good, **change}, self.root), change)
        events, problems = log_event.read(self.root)
        self.assertEqual((len(events), problems, events[0]["note"]), (2, [], "ü"))
        with open(self.root / EVENTS, "a") as log:
            log.write("{broken\n")
        self.assertIn(":3:", log_event.read(self.root)[1][0])


class Publish(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.folder)
        self.place = self.folder / "game.rbxl"
        self.place.write_bytes(b"<roblox!\x89\xff\r\nDATA")
        self.requests = []

    def run_tool(self, answers, *flags, env=ENV, file=None):
        answers = iter(answers)

        def send(request):
            self.requests.append(request)
            answer = next(answers)
            if isinstance(answer, Exception):
                raise answer
            return answer
        return quiet(lambda: publish_place.main([str(file or self.place), *flags], env, send, sleep=lambda _: None))

    def test_dry_run_is_default_and_sends_nothing(self):
        code, out, _ = self.run_tool([], env={})
        self.assertEqual((code, self.requests), (0, []))
        self.assertIn("DRY RUN", out)

    def test_success(self):
        code, out, err = self.run_tool([
            (200, '{"path":"operations/abc-1"}'), OSError("reset"), (503, ""), (200, '{"done":false}'),
            (200, '{"done":true,"response":{"revisionId":"7","isPublished":true}}')], "--publish")
        self.assertEqual(code, 0, err)
        self.assertIn("revision 7", out)
        for private in ("secret-key", "1111111", "2222222"):
            self.assertNotIn(private, out + err)
        first = self.requests[0]
        self.assertEqual((first.get_method(), first.full_url), ("PATCH", "https://apis.roblox.com/assets/v1/assets/1111111"))
        self.assertEqual(first.get_header("X-api-key"), "secret-key")
        self.assertIn(b'{"assetId": 1111111, "assetType": "Place", "published": true}', first.data)
        self.assertIn(self.place.read_bytes(), first.data)
        self.assertEqual(self.requests[1].full_url, "https://apis.roblox.com/assets/v1/operations/abc-1")

    def test_failures(self):
        started = (200, '{"path":"operations/a"}')
        cases = {"HTTP 403": [(403, "user 1234567 has no scope")], "may still have been accepted": [OSError("timeout")],
                 "no operation id": [(200, '{"path":"../x"}')], "unexpected answer": [(200, "<html>")],
                 "could not publish": [started, (200, '{"done":true,"error":{"code":3,"message":"bad"}}')],
                 "NOT published": [started, (200, '{"done":true,"response":{"revisionId":"2","isPublished":false}}')],
                 "HTTP 404": [started, (404, "gone")]}
        for expected, answers in cases.items():
            with self.subTest(expected):
                code, _, err = self.run_tool(answers, "--publish")
                self.assertEqual(code, 1)
                self.assertIn(expected, err)
                self.assertNotIn("1234567", err)

    def test_timeout(self):
        now = iter(range(0, 100, 2))
        with self.assertRaisesRegex(publish_place.PublishError, "not finished"):
            publish_place.wait("a", "k", lambda _: (200, '{"done":false}'), 9, 3, clock=lambda: next(now), sleep=lambda _: None)

    def test_bad_input_never_reaches_the_network(self):
        fake = self.folder / "fake.rbxl"
        fake.write_text("hello")
        text = self.folder / "game.txt"
        text.write_text("x")
        for file in (fake, text, self.folder / "missing.rbxl"):
            self.assertEqual(self.run_tool([], "--publish", file=file)[0], 1)
        for change in ({"ROBLOX_API_KEY": ""}, {"ROBLOX_PLACE_ID": "1/../2"}, {"ROBLOX_UNIVERSE_ID": ""}):
            self.assertEqual(self.run_tool([], "--publish", env={**ENV, **change})[0], 1)
        self.assertEqual(self.requests, [])


class Dashboard(Workspace):
    def test_hostile_text_cannot_break_out(self):
        data = load(TASKS)
        evil = "</script><script>alert(1)</script><img src=x onerror=alert(1)>\u2028"
        data["tasks"][0]["title"] = evil
        (self.root / TASKS).write_text(json.dumps(data))
        page = build_dashboard.build(self.root)
        self.assertEqual(page.count("<script"), 2)
        self.assertNotIn("<img src=x", page)
        self.assertEqual(build_dashboard.embedded(page)["tasks"][0]["title"], evil)

    def test_no_external_requests_and_policy(self):
        page = build_dashboard.build(self.root)
        self.assertIn("default-src 'none'", page)
        for forbidden in ("<link", "@import", "fetch(", "XMLHttpRequest", "innerHTML", "src=\"http"):
            self.assertNotIn(forbidden, page)

    def test_statuses_and_german_titles(self):
        page = build_dashboard.build(self.root)
        self.assertIn('<html lang="de">', page)
        labels = re.search(r"const LABEL = \{(.*?)\};", page)[1]
        self.assertEqual(re.findall(r'(\w+): "([^"]+)"', labels), [
            ("planned", "Geplant"), ("ready", "Bereit"), ("in_progress", "In Bearbeitung"), ("waiting", "Wartet auf Abhängigkeit"),
            ("in_review", "In Review"), ("in_test", "In Test"), ("blocked", "Blockiert"), ("accepted", "Abgenommen")])
        data = load(TASKS)
        for item in data["phases"] + data["gates"] + data["tasks"] + load(AGENTS)["agents"]:
            self.assertTrue(item.get("title_de"), item["id"])
        for name in ("AGENT_REGISTRY.md", "TASK_STATUS.md"):
            self.assertNotIn(data["tasks"][0]["title_de"], (ROOT / name).read_text(encoding="utf-8"))

    def test_empty_german_title_is_rejected(self):
        data = load(TASKS)
        data["gates"][0]["title_de"] = " "
        self.assertIn("title_de", "\n".join(task_tool.validate(data, {a["id"] for a in load(AGENTS)["agents"]})))

    def test_needle_has_no_motion(self):
        """Runs everywhere: nothing in the page may move the gauge away from the value in the data."""
        template = (ROOT / "tools/studio/dashboard_template.html").read_text(encoding="utf-8")
        self.assertNotRegex(template, r"animation|@keyframes|<animate|\.animate\(")
        for rule in re.findall(r"[^{}]*needle[^{}]*\{[^}]*\}", template.split("</style>")[0]):
            self.assertNotRegex(rule, r"transform|transition|rotate")

    def test_rendered_needle_and_layout(self):
        """Compares the drawn needle with the data in Chromium, frame by frame, and checks four screen widths."""
        node = shutil.which("node")
        if not node or subprocess.run([node, "-e", "require('playwright')"], capture_output=True).returncode:
            self.skipTest("node with playwright is not installed")
        original = load(TASKS)
        original["tasks"][0].pop("title_de")  # exercises the English fallback
        for passed in (0, 3, 10):
            data = copy.deepcopy(original)
            done = {t for g in data["gates"][:passed] for t in g["tasks"]}
            for task in data["tasks"]:
                if task["id"] in done:
                    task["status"] = "accepted"
            (self.root / TASKS).write_text(json.dumps(data))
            page = self.root / f"{passed}.html"
            page.write_text(build_dashboard.build(self.root), encoding="utf-8")
            angle = -120 + 240 * passed / len(data["gates"])
            with self.subTest(passed=passed):
                run = subprocess.run([node, str(Path(__file__).with_name("dashboard_browser.js")), str(page), str(angle), "T-00-01 " + original["tasks"][0]["title"]],
                                     capture_output=True, text=True, timeout=180)
                self.assertEqual(run.returncode, 0, run.stdout + run.stderr)

    def test_empty_project_is_reported_as_empty(self):
        found = build_dashboard.collect(self.root)
        self.assertEqual((found["checks"], found["assets"], found["benchmarks"], found["events"]), ([], [], [], []))
        self.assertFalse(found["sources"]["checks"]["found"])

    def test_screenshots_carry_caption_and_picture(self):
        shots = {s["file"]: s for s in build_dashboard.collect_screenshots(ROOT)}
        listed = {p.name for p in (ROOT / "docs/screenshots").glob("*.webp")}
        self.assertEqual(set(shots), listed)
        for shot in shots.values():
            self.assertTrue(shot["data"].startswith("data:image/"))
            self.assertTrue(all(shot[key] for key in ("area", "title", "text", "state", "time")))

    def test_report_takes_the_numbers_of_the_check(self):
        log = "PASS headless-1 RESULT headless PASS: 7 checks passed, 0 failed\nPASS test-world_a RESULT passed=2 failed=0\nPASS test-world_b RESULT passed=3 failed=0\n"
        report = (ROOT / "TEST_REPORT.md").read_text(encoding="utf-8")
        changed = ship.with_numbers(report, *ship.counts(log))
        self.assertIn("| 7 checks passed, 0 failed |", changed)
        self.assertRegex(changed, r"\| world \([^|]*\| 5 \| 0 \|")
        self.assertIn("| **Total** | **5** |", changed)
        with self.assertRaises(SystemExit):
            ship.with_numbers(report, {"unknown": 1}, 0)

    def test_feature_comes_back_from_the_work_copy(self):
        repo, folder = self.root / "repo", self.root / "feature"
        repo.mkdir()

        def git(*command):
            subprocess.run(["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@t", *command], check=True, stdout=subprocess.DEVNULL)

        for name in ("keep", "change", "gone"):
            (repo / name).write_text(name)
        git("init", "-q")
        git("add", "-A")
        git("commit", "-qm", "a")
        finished = []
        saved = ship.ROOT, ship.finish
        ship.ROOT, ship.finish = repo, lambda clean: finished.append(clean) or 0
        self.addCleanup(lambda: (setattr(ship, "ROOT", saved[0]), setattr(ship, "finish", saved[1])))
        quiet(lambda: ship.start(folder))
        (folder / "work/change").write_text("new")
        (folder / "work/gone").unlink()
        (folder / "work/src").mkdir()
        (folder / "work/src/added").write_text("x")
        (folder / "work/build").mkdir()
        (folder / "work/build/junk").write_text("x")

        def fake(result):
            def full_check(clean):
                (clean / "check.log").write_text(f"PASS\nexit {result}\n")
                return result
            return full_check

        full_check = ship.full_check
        self.addCleanup(lambda: setattr(ship, "full_check", full_check))
        ship.full_check = fake(1)
        ship.check(folder)
        with self.assertRaisesRegex(SystemExit, "did not pass"):
            ship.land(folder)
        ship.full_check = fake(0)
        ship.check(folder)
        (folder / "work/keep").write_text("late")
        with self.assertRaisesRegex(SystemExit, "after the check"):
            ship.land(folder)
        (folder / "work/keep").write_text("keep")
        (repo / "change").write_text("other work")
        with self.assertRaisesRegex(SystemExit, "merge by hand: change"):
            ship.land(folder)
        self.assertTrue((repo / "gone").exists())
        (repo / "change").write_text("change")
        quiet(lambda: ship.land(folder))
        self.assertEqual({p.name for p in repo.iterdir()}, {".git", "keep", "change", "src"})
        self.assertEqual((repo / "change").read_text(), "new")
        self.assertEqual(finished, [folder / "clean"])

    def test_jobs_never_block_for_long(self):
        def job(*command, wait="1"):
            done = subprocess.run([str(ROOT / "tools/studio/job.sh"), *command], text=True, capture_output=True,
                                  env={"PATH": "/usr/bin:/bin", "JOBS_DIR": str(self.root / "jobs"), "JOB_WAIT": wait})
            return done.returncode, done.stdout

        self.assertEqual(job("start", "slow", "bash", "-c", "sleep 3; echo 'a  b'; exit 7")[0], 0)
        self.assertEqual(job("start", "slow", "true")[0], 1)
        self.assertEqual(job("wait", "slow")[0], 75)
        code, text = job("wait", "slow", wait="20")
        self.assertEqual(code, 7)
        self.assertIn("a  b", text)
        self.assertEqual(job("wait", "missing")[0], 2)
        self.assertEqual(job("start", "../x", "true")[0], 2)

    def test_tiers(self):
        agents = load(AGENTS)["agents"]
        self.assertIn("model: sonnet", generate_agents.render_agent(next(a for a in agents if a["tier"] == "standard"), agents))
        self.assertNotIn("model:", generate_agents.render_agent(next(a for a in agents if a["tier"] == "deep"), agents))
        broken = copy.deepcopy(agents)
        broken[0]["tier"] = "huge"
        self.assertTrue(any("tier" in p for p in generate_agents.validate(broken)))

    def test_checks_and_github_files(self):
        folder = self.root / "build/check"
        folder.mkdir(parents=True)
        (folder / "lint.code").write_text("0\n")
        (folder / "test-a.code").write_text("1\n")
        (folder / "test-a.log").write_text("line\nRESULT 3 passed, 1 failed\n")
        (folder / "types.log").write_text("still running")
        checks = {c["name"]: c for c in build_dashboard.collect(self.root)["checks"]}
        self.assertEqual({n: c["state"] for n, c in checks.items()}, {"lint": "passed", "test-a": "failed", "types": "unfinished"})
        self.assertEqual(checks["test-a"]["result"], "RESULT 3 passed, 1 failed")
        github = self.root / "gh"
        github.mkdir()
        (github / "runs.json").write_text(json.dumps({"workflow_runs": [{"name": "CI", "html_url": "javascript:alert(1)", "conclusion": "success"}]}))
        self.assertIsNone(build_dashboard.collect(self.root, github)["runs"][0]["url"])


if __name__ == "__main__":
    unittest.main()
