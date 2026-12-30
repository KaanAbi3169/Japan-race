#!/usr/bin/env python3
"""Build dashboard/index.html, one self-contained page, from files that exist in the repository.

Usage: build_dashboard.py [--github-dir build/github] [--out dashboard/index.html]
--github-dir may hold saved answers of the GitHub API: runs.json (/actions/runs) and pulls.json (/pulls).
A source that is missing is shown as missing; nothing is estimated. The page is in German because the owner reads it;
it prefers title_de and falls back to the English title.
"""
import argparse
import base64
import hashlib
import io
import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import log_event
from common import AGENTS, EVENTS, ROOT, TASKS, load
from tasks import ready_queue, unlocks

TEMPLATE = Path(__file__).with_name("dashboard_template.html")
IMAGE_TYPES = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".webp": "image/webp"}
SCREENSHOTS = "docs/screenshots/index.json"
MAX_IMAGES, MAX_LOG, MAX_RAW_IMAGE = 24, 4000, 300_000


def iso(timestamp):
    return datetime.fromtimestamp(timestamp, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def tail(path, limit=MAX_LOG):
    text = re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", path.read_text(encoding="utf-8", errors="replace"))
    return text if len(text) <= limit else f"[die ersten {len(text) - limit} Zeichen fehlen hier]\n{text[-limit:]}"


def safe_url(url):
    return url if isinstance(url, str) and url.startswith("https://") else None


def git(root, *args):
    result = subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True)
    return result.stdout if result.returncode == 0 else ""


def collect_git(root):
    # In a folder outside any repository every command is empty; never pick up a parent repository.
    if Path(git(root, "rev-parse", "--show-toplevel").strip() or "/nonexistent") != Path(root).resolve():
        return {"commits": [], "branches": [], "head": None, "uncommitted": 0, "web": None}
    commits = [dict(zip(("sha", "time", "author", "subject"), line.split("\x1f"), strict=True))
               for line in git(root, "log", "-n", "60", "--format=%h%x1f%cI%x1f%an%x1f%s").splitlines()]
    branches = [dict(zip(("name", "sha", "time"), line.split("\x1f"), strict=True))
                for line in git(root, "for-each-ref", "refs/heads", "refs/remotes",
                                "--format=%(refname:short)%1f%(objectname:short)%1f%(committerdate:iso-strict)").splitlines()]
    remote = re.search(r"github\.com[:/]([\w.-]+/[\w.-]+?)(?:\.git)?/?$", git(root, "remote", "get-url", "origin").strip())
    return {"commits": commits, "branches": branches, "head": git(root, "rev-parse", "--abbrev-ref", "HEAD").strip() or None,
            "uncommitted": len(git(root, "status", "--porcelain").splitlines()),
            "web": f"https://github.com/{remote[1]}" if remote else None}


def collect_checks(root):
    folder, checks = root / "build/check", []
    for name in sorted({p.stem for p in folder.glob("*") if p.suffix in (".code", ".log")}):
        code, log = folder / f"{name}.code", folder / f"{name}.log"
        value = code.read_text().strip() if code.exists() else None
        text = tail(log) if log.exists() else ""
        result = [line for line in text.splitlines() if line.startswith("RESULT")]
        checks.append({"name": name, "state": "unfinished" if value is None else "passed" if value == "0" else "failed",
                       "code": value, "result": result[-1] if result else None, "log": text,
                       "time": iso((code if code.exists() else log).stat().st_mtime)})
    return checks


def thumbnail(path):
    """Data URI of a small preview, or None when it cannot be made small enough."""
    raw, mime = path.read_bytes(), IMAGE_TYPES[path.suffix.lower()]
    try:
        from PIL import Image
        with Image.open(io.BytesIO(raw)) as image:
            image.thumbnail((960, 960))
            out = io.BytesIO()
            image.convert("RGB").save(out, "WEBP", quality=78)
            raw, mime = out.getvalue(), "image/webp"
    except ImportError:
        if len(raw) > MAX_RAW_IMAGE:
            return None
    except OSError:
        return None  # not a readable image, for example while it is being written
    return f"data:{mime};base64,{base64.b64encode(raw).decode()}"


def collect_assets(root):
    """Manifests with their scalar facts. Images belong to the manifest whose stem is part of their path."""
    base = root / "assets"
    images = [p for p in sorted(base.rglob("*")) if p.suffix.lower() in IMAGE_TYPES and re.search(r"preview|render", p.as_posix()[len(str(base)):])]
    assets, used = [], 0
    for path in sorted((base / "manifests").glob("**/*.json")):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
            error = None if isinstance(data, dict) else "Das Manifest ist kein JSON-Objekt"
        except (json.JSONDecodeError, UnicodeDecodeError) as problem:
            data, error = {}, str(problem)
        data = data if isinstance(data, dict) else {}
        facts = {k: v for k, v in data.items() if isinstance(v, (str, int, float, bool))}
        facts.update({f"{k}.{k2}": v2 for k, v in data.items() if isinstance(v, dict) for k2, v2 in v.items() if isinstance(v2, (str, int, float, bool))})
        facts.update({f"{k} (entries)": len(v) for k, v in data.items() if isinstance(v, list)})
        assets.append({"name": str(data.get("name") or path.stem), "key": path.stem, "file": path.relative_to(root).as_posix(),
                       "facts": facts, "error": error, "images": [], "time": iso(path.stat().st_mtime)})
    for image in images:
        name = image.relative_to(root).as_posix()
        home = next((a for a in assets if a["key"] in name), None)
        if home is None:
            home = {"name": image.parent.relative_to(root).as_posix(), "key": image.parent.as_posix(), "file": None,
                    "facts": {}, "error": "Manifest fehlt", "images": [], "time": iso(image.stat().st_mtime)}
            assets.append(home)
        data = thumbnail(image) if used < MAX_IMAGES else None
        used += data is not None
        home["images"].append({"file": name, "data": data})
    return assets


def collect_screenshots(root):
    """Pictures of docs/screenshots with their German captions, as listed in index.json."""
    path = root / SCREENSHOTS
    if not path.exists():
        return []
    shots = json.loads(path.read_text(encoding="utf-8"))["screenshots"]
    return [{**shot, "data": thumbnail(path.parent / shot["file"])} for shot in shots]


def collect_vehicles(root):
    """Vehicle specs in the catalog folder; display names come from src/vehicles/Catalog.luau when listed there."""
    index = root / "src/vehicles/Catalog.luau"
    names = dict(re.findall(r'require\("\./catalog/(\w+)"\).*?\bname = "([^"\n]+)"', index.read_text(encoding="utf-8"), re.S)) if index.exists() else {}
    out = []
    for path in sorted((root / "src/vehicles/catalog").glob("*.luau")):
        drive = re.search(r'\blayout\s*=\s*"([^"\n]+)"', path.read_text(encoding="utf-8"))
        out.append({"id": path.stem, "name": names.get(path.stem), "drive": drive and drive[1].upper(),
                    "model": (root / "src/roblox/meshes" / path.stem / "init.luau").exists()})
    return out


def sections(path, level):
    """Split a Markdown file into {title, text} at headings of the given level."""
    if not path.exists():
        return []
    parts = re.split(rf"^{'#' * level} +(.+)$", path.read_text(encoding="utf-8"), flags=re.M)
    return [{"title": t.strip(), "text": b.strip()} for t, b in zip(parts[1::2], parts[2::2])]


def collect_docs(root):
    decisions = []
    for part in sections(root / "MASTER_PLAN.md", 2):
        if part["title"].lower() == "decisions":
            decisions = [{"title": re.sub(r"[*`]", "", m[1]).rstrip("."), "text": m[2], "file": "MASTER_PLAN.md"}
                         for m in re.finditer(r"^\* \*\*(.+?)\*\* +(.+)$", part["text"], flags=re.M)]
    for path in sorted((root / "docs/tech-decisions").glob("*.md")):
        text = path.read_text(encoding="utf-8")
        title, _, body = text.lstrip().partition("\n")
        decisions.append({"title": title.lstrip("# "), "text": body.strip(), "file": path.relative_to(root).as_posix()})
    return decisions, [{**s, "file": "KNOWN_ISSUES.md"} for s in sections(root / "KNOWN_ISSUES.md", 2)]


def collect_github(folder):
    def read(name):
        path = folder / name
        return json.loads(path.read_text(encoding="utf-8")) if path.exists() else None
    runs, pulls = read("runs.json"), read("pulls.json")
    runs = [{"name": r.get("name"), "branch": r.get("head_branch"), "sha": str(r.get("head_sha", ""))[:7],
             "state": r.get("conclusion") or r.get("status"), "time": r.get("created_at"), "url": safe_url(r.get("html_url"))}
            for r in (runs or {}).get("workflow_runs", [])[:30]] if isinstance(runs, dict) else []
    pulls = [{"title": p.get("title"), "number": p.get("number"), "state": p.get("state"), "url": safe_url(p.get("html_url"))}
             for p in pulls[:30]] if isinstance(pulls, list) else []
    return runs, pulls


def collect(root=ROOT, github_dir=None):
    root = Path(root)
    github_dir = Path(github_dir) if github_dir else root / "build/github"
    graph, agents = load(TASKS, root), load(AGENTS, root)["agents"]
    events, event_problems = log_event.read(root)
    checks, assets, vehicles, history = collect_checks(root), collect_assets(root), collect_vehicles(root), collect_git(root)
    decisions, issues = collect_docs(root)
    screenshots = collect_screenshots(root)
    runs, pulls = collect_github(github_dir)
    bench_files = [p for d in ("build/benchmarks", "benchmarks/results") for p in sorted((root / d).glob("*")) if p.suffix in (".json", ".txt", ".csv", ".md", ".log")]
    benchmarks = [{"name": p.name, "file": p.relative_to(root).as_posix(), "text": tail(p, 8000), "time": iso(p.stat().st_mtime)} for p in bench_files]
    weight = unlocks(graph["tasks"])
    source = lambda text, found, updated=None: {"text": text, "found": bool(found), "updated": updated}
    mtime = lambda name: iso((root / name).stat().st_mtime) if (root / name).exists() else None
    latest = lambda items: max((i["time"] for i in items), default=None)
    return {
        "generated": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "phases": graph["phases"], "gates": graph["gates"], "tasks": graph["tasks"], "unlocks": weight,
        "ready": [t["id"] for t in ready_queue(graph["tasks"])], "agents": agents, "events": events, "eventProblems": event_problems,
        "checks": checks, "runs": runs, "pulls": pulls, "benchmarks": benchmarks, "assets": assets, "vehicles": vehicles, "screenshots": screenshots,
        "decisions": decisions, "issues": issues, "git": history,
        "sources": {
            "tasks": source(TASKS, True, mtime(TASKS)), "agents": source(AGENTS, True, mtime(AGENTS)),
            "events": source(EVENTS, events, mtime(EVENTS)), "checks": source("build/check, geschrieben von tools/check.sh", checks, latest(checks)),
            "runs": source("gespeicherte Antwort der GitHub-API in build/github", runs or pulls), "benchmarks": source("build/benchmarks und benchmarks/results", benchmarks, latest(benchmarks)),
            "assets": source("assets/manifests und Vorschaubilder in assets", assets, latest(assets)), "vehicles": source("src/vehicles/catalog und src/roblox/meshes", vehicles),
            "screenshots": source("docs/screenshots", screenshots, max((s["time"] for s in screenshots), default=None)),
            "decisions": source("MASTER_PLAN.md und docs/tech-decisions (englisch)", decisions, mtime("MASTER_PLAN.md")),
            "issues": source("KNOWN_ISSUES.md (englisch)", issues, mtime("KNOWN_ISSUES.md")), "git": source("git log und git branch", history["commits"])}}


def embed(data):
    text = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
    for char in "<>&\u2028\u2029":
        text = text.replace(char, f"\\u{ord(char):04x}")
    return text


def embedded(page):
    """Data block of a built page, for tests."""
    return json.loads(re.search(r'<script id="data" type="application/json">(.*?)</script>', page, re.S)[1])


def build(root=ROOT, github_dir=None):
    page = TEMPLATE.read_text(encoding="utf-8")
    digest = lambda text: "'sha256-" + base64.b64encode(hashlib.sha256(text.encode()).digest()).decode() + "'"
    style = re.search(r"<style>(.*?)</style>", page, re.S)[1]
    script = re.search(r"<script>(.*?)</script>", page, re.S)[1]
    policy = f"default-src 'none'; img-src data:; style-src {digest(style)}; script-src {digest(script)}; base-uri 'none'; form-action 'none'"
    return page.replace("__POLICY__", policy, 1).replace("__DATA__", embed(collect(root, github_dir)), 1)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--github-dir")
    parser.add_argument("--out", default=str(ROOT / "dashboard/index.html"))
    args = parser.parse_args()
    html = build(ROOT, args.github_dir)
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(html, encoding="utf-8")
    print(f"{args.out}: {len(html.encode()) // 1024} KiB")
