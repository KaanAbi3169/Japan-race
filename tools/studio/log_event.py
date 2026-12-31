#!/usr/bin/env python3
"""Append one REAL agent run event to studio/events.jsonl. Existing lines are never changed.

Example: log_event.py --agent damage-model --roles RJ-017,RJ-019 --task T-03-01 --event started --note "..."
         log_event.py --check
"""
import argparse
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from common import AGENTS, EVENTS, ROOT, TASKS, load, report

KINDS = ("started", "progress", "handed_over", "reviewed", "rejected", "accepted", "failed", "stopped")
FIELDS = ("time", "agent", "roles", "task", "event", "note")


def parse_time(text):
    moment = datetime.fromisoformat(text.replace("Z", "+00:00"))
    if moment.tzinfo is None:
        raise ValueError("time needs a zone, for example 2026-01-31T12:00:00Z")
    return moment


def problems_in(event, roles, tasks):
    if not isinstance(event, dict) or set(event) != set(FIELDS):
        return [f"fields must be exactly {', '.join(FIELDS)}"]
    out = []
    try:
        parse_time(event["time"])
    except (ValueError, AttributeError, TypeError) as error:
        out.append(f"bad time: {error}")
    if not isinstance(event["agent"], str) or not event["agent"].strip():
        out.append("agent is empty")
    if not isinstance(event["note"], str):
        out.append("note must be text")
    if not isinstance(event["roles"], list) or not event["roles"]:
        out.append("roles must be a non-empty list")
    else:
        out += [f"unknown role {r}" for r in event["roles"] if r not in roles]
    if event["task"] is not None and event["task"] not in tasks:
        out.append(f"unknown task {event['task']}")
    if event["event"] not in KINDS:
        out.append(f"event must be one of {', '.join(KINDS)}")
    return out


def read(root=ROOT):
    """Return (events, problems) of the log."""
    roles = {a["id"] for a in load(AGENTS, root)["agents"]}
    tasks = {t["id"] for t in load(TASKS, root)["tasks"]}
    events, problems = [], []
    path = Path(root) / EVENTS
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines() if path.exists() else [], 1):
        if not line.strip():
            continue
        try:
            event = json.loads(line)
        except json.JSONDecodeError as error:
            problems.append(f"{EVENTS}:{number}: {error}")
            continue
        found = problems_in(event, roles, tasks)
        problems += [f"{EVENTS}:{number}: {p}" for p in found]
        if not found:
            events.append(event)
    return events, problems


def append(event, root=ROOT):
    roles = {a["id"] for a in load(AGENTS, root)["agents"]}
    tasks = {t["id"] for t in load(TASKS, root)["tasks"]}
    problems = problems_in(event, roles, tasks)
    if not problems:
        with open(Path(root) / EVENTS, "a", encoding="utf-8") as log:
            log.write(json.dumps(event, ensure_ascii=False) + "\n")
    return problems


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="validate the log and write nothing")
    parser.add_argument("--agent")
    parser.add_argument("--roles", help="comma separated role ids")
    parser.add_argument("--task")
    parser.add_argument("--event", choices=KINDS)
    parser.add_argument("--note", default="")
    parser.add_argument("--time", help="ISO time with zone; default is now")
    args = parser.parse_args()
    if args.check:
        sys.exit(report(read()[1], "event log ok"))
    if not (args.agent and args.roles and args.event):
        parser.error("--agent, --roles and --event are required")
    entry = {"time": args.time or datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "agent": args.agent,
             "roles": args.roles.split(","), "task": args.task, "event": args.event, "note": args.note}
    sys.exit(report(append(entry), "event logged"))
