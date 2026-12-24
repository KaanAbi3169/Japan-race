"""Shared paths and helpers for the studio tools (standard library only)."""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
AGENTS = "studio/agents.json"
TASKS = "studio/tasks.json"
EVENTS = "studio/events.jsonl"
STATUSES = ("planned", "ready", "in_progress", "waiting", "in_review", "in_test", "blocked", "accepted")
STATUS_LABEL = {s: s.replace("_", " ") for s in STATUSES}


def load(relative, root=ROOT):
    return json.loads((Path(root) / relative).read_text(encoding="utf-8"))


def find_cycle(graph):
    """Return one cycle as a list of node ids, or None. graph: node -> iterable of successors."""
    state = {}
    for start in graph:
        if start in state:
            continue
        state[start] = 1
        path = [start]
        stack = [iter(graph[start])]
        while stack:
            for node in stack[-1]:
                if node not in graph:
                    continue
                if state.get(node) == 1:
                    return path[path.index(node):] + [node]
                if node not in state:
                    state[node] = 1
                    path.append(node)
                    stack.append(iter(graph[node]))
                    break
            else:
                state[path.pop()] = 2
                stack.pop()
    return None


def german_problems(items, key):
    """title_de is optional, but an empty or non-text value would show up as a blank title."""
    return [f"{item.get(key)}: title_de must be non-empty text or left out" for item in items
            if "title_de" in item and not (isinstance(item["title_de"], str) and item["title_de"].strip())]


def cell(text):
    """Escape text for a Markdown table cell."""
    return str(text).replace("|", "\\|").replace("\n", " ")


def report(problems, ok):
    for problem in problems:
        print(f"ERROR {problem}", file=sys.stderr)
    if not problems:
        print(ok)
    return 1 if problems else 0


def sync(files, check, root=ROOT):
    """Write generated files, or in check mode return a list of those that differ."""
    problems = []
    for relative, content in files.items():
        path = Path(root) / relative
        current = path.read_text(encoding="utf-8") if path.exists() else None
        if current == content:
            continue
        if check:
            problems.append(f"{relative} is out of date; run the generator")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8")
    return problems
