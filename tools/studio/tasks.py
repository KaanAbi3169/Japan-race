#!/usr/bin/env python3
"""Validate studio/tasks.json, generate TASK_STATUS.md and print the ready queue.

Usage: tasks.py generate | check | ready
"""
import argparse
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from common import AGENTS, ROOT, STATUS_LABEL, STATUSES, TASKS, cell, find_cycle, german_problems, load, report, sync

# Work may start on a dependency that is handed over but not accepted yet; acceptance is stricter.
HANDED_OVER = ("in_review", "in_test", "accepted")


def missing(task, by_id):
    """Dependencies that are not handed over yet."""
    return [d for d in task["dependsOn"] if by_id[d]["status"] not in HANDED_OVER]


def evidence_exists(link, root):
    """Local paths must exist. URLs and commit:<sha> are references, checked for shape only."""
    if link.startswith("commit:"):
        return bool(re.fullmatch(r"commit:[0-9a-f]{7,40}", link))
    return link.startswith("https://") or (Path(root) / link).exists()


def validate(data, roles, root=ROOT):
    problems = german_problems(data["phases"] + data["gates"] + data["tasks"], "id")
    by_id = {}
    phases = {p["id"] for p in data["phases"]}
    for t in data["tasks"]:
        if t["id"] in by_id:
            problems.append(f"{t['id']}: duplicate id")
        by_id[t["id"]] = t
    graph = {}
    for t in data["tasks"]:
        tid = t["id"]
        if t["phase"] not in phases:
            problems.append(f"{tid}: unknown phase {t['phase']}")
        if t["status"] not in STATUSES:
            problems.append(f"{tid}: unknown status {t['status']}")
        for field in ("owner", "reviewer"):
            if t[field] not in roles:
                problems.append(f"{tid}: unknown {field} {t[field]}")
        if t["owner"] == t["reviewer"]:
            problems.append(f"{tid}: owner and reviewer are the same role")
        if not t["title"].strip() or not t["acceptance"]:
            problems.append(f"{tid}: title or acceptance criteria missing")
        unknown = [d for d in t["dependsOn"] if d not in by_id]
        if unknown:
            problems.append(f"{tid}: unknown dependencies {unknown}")
        graph[tid] = [d for d in t["dependsOn"] if d in by_id]
        for link in t["evidence"]:
            if not evidence_exists(link, root):
                problems.append(f"{tid}: evidence not found: {link}")
        if t["status"] in HANDED_OVER and not t["evidence"]:
            problems.append(f"{tid}: {STATUS_LABEL[t['status']]} needs evidence")
        if t["status"] == "accepted":
            if t.get("acceptedBy") != t["reviewer"]:
                problems.append(f"{tid}: accepted needs acceptedBy = reviewer {t['reviewer']}")
            for d in graph[tid]:
                if by_id[d]["status"] != "accepted":
                    problems.append(f"{tid}: accepted although {d} is not")
        elif t.get("acceptedBy"):
            problems.append(f"{tid}: acceptedBy set but status is {t['status']}")
        if (t["status"] == "blocked") != bool(t.get("blocker")):
            problems.append(f"{tid}: a blocker text belongs to status blocked and only there")
        if t["status"] == "ready" and not unknown and missing(t, by_id):
            problems.append(f"{tid}: ready but waits for {missing(t, by_id)}")
    cycle = find_cycle(graph)
    if cycle:
        problems.append("dependency cycle: " + " -> ".join(cycle))
    for gate in data["gates"]:
        unknown = [x for x in gate["tasks"] if x not in by_id]
        if unknown or not gate["tasks"]:
            problems.append(f"gate {gate['id']}: missing or unknown tasks {unknown}")
    return problems


def unlocks(tasks):
    """Task id -> number of tasks that directly or indirectly wait for it."""
    children = {t["id"]: [] for t in tasks}
    for t in tasks:
        for d in t["dependsOn"]:
            children[d].append(t["id"])

    def count(tid):
        seen, stack = set(), list(children[tid])
        while stack:
            node = stack.pop()
            if node not in seen:
                seen.add(node)
                stack.extend(children[node])
        return len(seen)
    return {tid: count(tid) for tid in children}


def ready_queue(tasks):
    weight = unlocks(tasks)
    return sorted((t for t in tasks if t["status"] == "ready"), key=lambda t: (t["priority"], -weight[t["id"]], t["id"]))


def gate_state(gate, by_id):
    done = sum(by_id[t]["status"] == "accepted" for t in gate["tasks"])
    return done, len(gate["tasks"])


def render(data, roles):
    tasks = data["tasks"]
    by_id = {t["id"]: t for t in tasks}
    weight = unlocks(tasks)
    count = lambda items, s: sum(t["status"] == s for t in items)
    lines = ["# Task status", "", "<!-- Generated from studio/tasks.json by tools/studio/tasks.py. Do not edit. -->", "",
             f"{count(tasks, 'accepted')} of {len(tasks)} tasks accepted. Only accepted tasks count as progress: accepted means "
             "evidence exists and a role other than the owner confirmed it.", "", "## Next up", ""]
    queue = ready_queue(tasks)
    lines += [f"{n}. **{t['id']}** {t['title']} ({roles[t['owner']]['name']}; unlocks {weight[t['id']]})" for n, t in enumerate(queue, 1)] or ["Nothing is ready."]
    for heading, wanted in (("Waiting for independent review", ("in_review", "in_test")), ("In progress", ("in_progress",)), ("Blocked", ("blocked",))):
        lines += ["", f"## {heading}", ""]
        rows = [t for t in tasks if t["status"] in wanted]
        for t in rows:
            who = roles[t["reviewer"] if wanted[0] == "in_review" else t["owner"]]["name"]
            lines.append(f"* **{t['id']}** {t['title']} ({who})" + (f": {t['blocker']}" if t["blocker"] else ""))
        if not rows:
            lines.append("None.")
    lines += ["", "## Quality gates", "", "| Gate | Question | Accepted tasks | State |", "|---|---|---|---|"]
    for g in data["gates"]:
        done, total = gate_state(g, by_id)
        lines.append(f"| {g['id']} {cell(g['title'])} | {cell(g['question'])} | {done} of {total} | {'passed' if done == total else 'open'} |")
    for p in data["phases"]:
        rows = [t for t in tasks if t["phase"] == p["id"]]
        lines += ["", f"## Phase {p['id']}: {p['title']} ({count(rows, 'accepted')} of {len(rows)} accepted)", "",
                  "| Task | Status | Owner | Reviewer | Depends on |", "|---|---|---|---|---|"]
        lines += [f"| {t['id']} {cell(t['title'])} | {STATUS_LABEL[t['status']]} | {roles[t['owner']]['name']} | "
                  f"{roles[t['reviewer']]['name']} | {', '.join(t['dependsOn']) or '-'} |" for t in rows]
    return "\n".join(lines) + "\n"


def run(command, root=ROOT):
    data = load(TASKS, root)
    roles = {a["id"]: a for a in load(AGENTS, root)["agents"]}
    problems = validate(data, roles, root)
    if problems:
        return problems
    if command == "ready":
        weight = unlocks(data["tasks"])
        for t in ready_queue(data["tasks"]):
            print(f"P{t['priority']} {t['id']} {t['title']} | {roles[t['owner']]['slug']} -> review {roles[t['reviewer']]['slug']} | unlocks {weight[t['id']]}")
        return []
    return sync({"TASK_STATUS.md": render(data, roles)}, command == "check", root)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("generate", "check", "ready"))
    sys.exit(report(run(parser.parse_args().command), "task graph ok"))
