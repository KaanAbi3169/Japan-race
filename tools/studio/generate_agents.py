#!/usr/bin/env python3
"""Validate studio/agents.json and generate .claude/agents/*.md and AGENT_REGISTRY.md.

Usage: generate_agents.py [--check]     --check writes nothing and fails on drift.
"""
import argparse
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from common import AGENTS, ROOT, cell, find_cycle, german_problems, load, report, sync

MARKER = "<!-- Generated from studio/agents.json by tools/studio/generate_agents.py. Do not edit. -->"
KINDS = ("owner", "qa", "reviewer")
KNOWN_TOOLS = {"Read", "Grep", "Glob", "Edit", "Write", "Bash", "WebFetch", "WebSearch"}
TEXT = ("name", "department", "mission", "testDuty", "documentationDuty", "improvementDuty")
# deep = model of the main session (physics, network, saving, money, security, geometry reviews); the others run cheaper
TIERS = {"deep": [], "standard": ["model: sonnet", "effort: medium"], "small": ["model: haiku"]}
SOURCE = ("src/", "assets/source/", "data/")


def prefix(pattern):
    """Literal part of a path pattern before its first wildcard."""
    return re.split(r"[*?\[]", pattern, maxsplit=1)[0]


def overlaps(a, b):
    """True when two patterns can match the same file (conservative for wildcards)."""
    pa, pb = prefix(a), prefix(b)
    if pa == a and pb == b:
        return a == b
    if pa == a:
        return a.startswith(pb)
    if pb == b:
        return b.startswith(pa)
    return pa.startswith(pb) or pb.startswith(pa)


def validate(agents):
    problems = german_problems(agents, "id")
    by_id = {}
    seen = {"slug": {}, "name": {}, "path": {}, "mission": {}, "testDuty": {}, "improvementDuty": {}}

    def unique(field, value, owner):
        if value in seen[field]:
            problems.append(f"{owner}: {field} {value!r} already used by {seen[field][value]}")
        seen[field][value] = owner

    for agent in agents:
        rid = agent.get("id", "?")
        if not re.fullmatch(r"RJ-\d{3}", rid):
            problems.append(f"{rid}: id must look like RJ-001")
        if rid in by_id:
            problems.append(f"{rid}: duplicate id")
        by_id[rid] = agent
        for field in TEXT:
            if not str(agent.get(field, "")).strip():
                problems.append(f"{rid}: {field} is empty")
        if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", agent.get("slug", "")):
            problems.append(f"{rid}: invalid slug")
        for field in ("slug", "name", "mission", "testDuty", "improvementDuty"):
            unique(field, agent.get(field), rid)
        if agent.get("kind") not in KINDS:
            problems.append(f"{rid}: kind must be one of {KINDS}")
        if agent.get("tier") not in TIERS:
            problems.append(f"{rid}: tier must be one of {tuple(TIERS)}")
        if len(agent.get("acceptance", [])) < 2:
            problems.append(f"{rid}: needs at least two acceptance criteria")
        tools = agent.get("tools", [])
        if not tools or set(tools) - KNOWN_TOOLS:
            problems.append(f"{rid}: missing or unknown tools {sorted(set(tools) - KNOWN_TOOLS)}")
        for path in agent.get("ownedPaths", []):
            unique("path", path, rid)
        if agent.get("kind") == "reviewer" and (agent.get("ownedPaths") or {"Edit", "Write"} & set(tools)):
            problems.append(f"{rid}: reviewers own nothing and have no editing tools")
        if agent.get("kind") == "qa":
            for path in agent.get("ownedPaths", []):
                if not path.startswith("tests/"):
                    problems.append(f"{rid}: QA roles are read-only on source and may own tests/ only, not {path}")

    reviewed = set()
    for agent in agents:
        rid = agent.get("id")
        for field in ("dependsOn", "reviews"):
            for other in agent.get(field, []):
                if other not in by_id:
                    problems.append(f"{rid}: {field} names unknown role {other}")
                elif other == rid:
                    problems.append(f"{rid}: {field} names itself")
        for other in agent.get("reviews", []):
            reviewed.add(other)
            for mine in agent.get("ownedPaths", []):
                for theirs in by_id.get(other, {}).get("ownedPaths", []):
                    if overlaps(mine, theirs) and any(theirs.startswith(s) for s in SOURCE):
                        problems.append(f"{rid}: reviews {other} but owns overlapping code {mine} / {theirs}")
    for agent in agents:
        if agent.get("kind") != "reviewer" and agent.get("id") not in reviewed:
            problems.append(f"{agent.get('id')}: {agent.get('name')} has no independent reviewer")
    cycle = find_cycle({a["id"]: a.get("dependsOn", []) for a in agents if "id" in a})
    if cycle:
        problems.append("dependency cycle: " + " -> ".join(cycle))
    return problems


def reviewers_of(agents, rid):
    return [a for a in agents if rid in a["reviews"]]


def scope_text(agent):
    if agent["kind"] == "reviewer":
        return ("You are read-only: inspect, run checks and return a verdict. Do not change any project file, "
                "also not through the shell. The author fixes, you re-check.")
    if agent["kind"] == "qa":
        return ("You may edit only the test files listed below. Everything else, in particular `src/`, is read-only: "
                "report defects to the owner instead of fixing them.")
    return ("Edit only the paths below. Where a more specific path belongs to another role, that role owns it. "
            "Planned paths may not exist yet.")


def render_agent(agent, agents):
    names = {a["id"]: a["name"] for a in agents}
    lead = {"owner": "Use to change or design", "qa": "Use to test independently", "reviewer": "Use to review"}[agent["kind"]]
    subject = ", ".join(agent["ownedPaths"][:3]) or ", ".join(names[r] for r in agent["reviews"]) + " output"
    description = f"{lead}: {subject}. {agent['mission']}"
    lines = ["---", f"name: {agent['slug']}", f"description: {json.dumps(description, ensure_ascii=False)}",
             f"tools: {', '.join(agent['tools'])}", *TIERS[agent["tier"]], "---", MARKER, "",
             f"You are the {agent['name']} ({agent['id']}, {agent['department']}) of REDLINE: JAPAN.", "",
             agent["mission"], "",
             "Read `ARCHITECTURE.md` and the brief you were given before you start, other files only when you need them. "
             "Keep command output short, and hand over in at most 40 lines.", "",
             "No command may take longer than 4 minutes: start long ones with `tools/studio/job.sh start <name> <command>` and call "
             "`tools/studio/job.sh wait <name>` until it is finished. Put several independent steps into one call. Look at one small "
             "picture instead of many large ones. The full `tools/check.sh` is run by the main session, not by you.", "",
             "## Scope", "", scope_text(agent), ""]
    lines += [f"* `{p}`" for p in agent["ownedPaths"]]
    if agent["ownedPaths"]:
        lines.append("")
    if agent["dependsOn"]:
        lines += ["Builds on: " + ", ".join(f"{names[r]} ({r})" for r in agent["dependsOn"]) + ".", ""]
    if agent["reviews"]:
        lines += ["Reviews: " + ", ".join(f"{names[r]} ({r})" for r in agent["reviews"]) + ".", ""]
    checked_by = reviewers_of(agents, agent["id"])
    if checked_by:
        lines += ["Default reviewers: " + ", ".join(f"{a['name']} ({a['id']})" for a in checked_by) + ". The task names the binding one; you never accept your own work.", ""]
    lines += ["## Acceptance criteria", ""] + [f"* {c}" for c in agent["acceptance"]] + ["", "## Duties", "",
              f"* Test: {agent['testDuty']}", f"* Document: {agent['documentationDuty']}",
              f"* Improve: {agent['improvementDuty']}", "", "## Report", "",
              "State what changed or was checked, the exact command and its result, what was NOT run (for example in Studio), "
              "and open risks. Never state a result you did not observe.", ""]
    return "\n".join(lines)


def render_registry(agents):
    names = {a["id"]: a["name"] for a in agents}
    lines = ["# Agent registry", "", MARKER, "",
             f"{len(agents)} roles. A role is a job description, not a running process: which agents really ran is recorded in "
             "`studio/events.jsonl`.", "",
             "* `owner` changes the listed paths. The most specific path wins when patterns nest.",
             "* `qa` writes tests only and is read-only on source.",
             "* `reviewer` owns nothing, has no editing tools and returns a verdict.", ""]
    department = None
    for a in agents:
        if a["department"] != department:
            department = a["department"]
            lines += [f"## {department}", "", "| Id | Role | Kind | Owned paths | Builds on | Reviewed by |", "|---|---|---|---|---|---|"]
        link = f"[{cell(a['name'])}](.claude/agents/{a['slug']}.md)"
        lines.append("| " + " | ".join([a["id"], link, a["kind"], "<br>".join(f"`{cell(p)}`" for p in a["ownedPaths"]) or "-",
                     ", ".join(a["dependsOn"]) or "-", ", ".join(x["id"] for x in reviewers_of(agents, a["id"])) or "-"]) + " |")
        index = agents.index(a)
        if index + 1 == len(agents) or agents[index + 1]["department"] != department:
            lines.append("")
    lines += ["## Review coverage", "", "| Reviewer | Reviews |", "|---|---|"]
    lines += [f"| {a['name']} | {', '.join(names[r] for r in a['reviews'])} |" for a in agents if a["reviews"]]
    return "\n".join(lines) + "\n"


def run(root=ROOT, check=False):
    agents = load(AGENTS, root)["agents"]
    problems = validate(agents)
    if problems:
        return problems
    files = {f".claude/agents/{a['slug']}.md": render_agent(a, agents) for a in agents}
    files["AGENT_REGISTRY.md"] = render_registry(agents)
    problems = sync(files, check, root)
    for path in sorted((Path(root) / ".claude/agents").glob("*.md")):
        relative = path.relative_to(root).as_posix()
        if relative not in files and MARKER in path.read_text(encoding="utf-8"):
            if check:
                problems.append(f"{relative} belongs to no registered role")
            else:
                path.unlink()
    return problems


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    sys.exit(report(run(check=args.check), "agent registry ok"))
