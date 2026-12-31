#!/usr/bin/env python3
"""One feature from the work copy to the commit, with little output.

  ship.py start <folder>     <folder>/work and <folder>/base: two exports of the last commit; agents work in work/
  ship.py check <folder>     clean copy of work/ in <folder>/clean, full check there, short result (about 15 minutes)
  ship.py land <folder>      brings the checked copy into the repository, stages it, then the same as finish

Without a work copy:

  ship.py verify <folder>    clean export of the git index into <folder> (must be new), full check there, short result
  ship.py finish <folder>    after a passed check: numbers of TEST_REPORT.md, TASK_STATUS.md, dashboard; stages them
"""
import collections
import filecmp
import re
import shutil
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from common import ROOT

LEAVE = shutil.ignore_patterns("build", ".tools", "sourcemap.json", "check.log", "__pycache__")
ROWS = {"racing": "race", "localization": "localization, shared", "shared": "localization, shared", "traffic-view": "traffic view", "world": "world ("}


def run(*command, **options):
    return subprocess.run(command, cwd=options.pop("cwd", ROOT), text=True, **options)


def counts(log):
    unit = collections.Counter()
    for test, name, passed in re.findall(r"^PASS (test-)?(\S+) RESULT passed=(\d+)", log, re.M):
        unit[name.split("_")[0] if test else name] += int(passed)
    return unit, sum(map(int, re.findall(r"PASS: (\d+) checks passed", log)))


def with_numbers(report, unit, headless):
    """The first table of packages and the headless row carry the numbers of the last full check."""
    rows = collections.Counter()
    for package, passed in unit.items():
        rows[ROWS.get(package, package)] += passed
    report = re.sub(r"\d+ checks passed, 0 failed", f"{headless} checks passed, 0 failed", report, count=1)
    for label, passed in rows.items():
        report, found = re.subn(rf"^(\| {re.escape(label)}[^|]*\| )\d+( \| 0 \|)$", rf"\g<1>{passed}\2", report, count=1, flags=re.M)
        if not found:
            raise SystemExit(f"TEST_REPORT.md has no row for {label}")
    return re.sub(r"(\| \*\*Total\*\* \| \*\*)\d+", rf"\g<1>{sum(unit.values())}", report, count=1)


def verify(folder):
    folder.mkdir(parents=True)
    run("git", "checkout-index", "-a", f"--prefix={folder.resolve()}/", check=True)
    return full_check(folder)


def full_check(folder):
    (folder / ".tools").symlink_to(ROOT / ".tools")
    done = run("tools/check.sh", cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    (folder / "check.log").write_text(f"{done.stdout}\nexit {done.returncode}\n")
    unit, headless = counts(done.stdout)
    print(f"exit {done.returncode}, {sum(unit.values())} unit tests, {headless} headless checks passed")
    if done.returncode:
        problems = [line for line in done.stdout.splitlines() if not line.startswith("PASS")]
        print("\n".join(line[:240] for line in problems[-30:]))
    return done.returncode


def git(*command):
    return run("git", *command, cwd=ROOT, check=True, stdout=subprocess.PIPE).stdout.strip()


def start(folder):
    if git("status", "--porcelain"):
        raise SystemExit("commit first: the work copy is made from the index")
    for name in ("base", "work"):
        (folder / name).mkdir(parents=True)
        git("checkout-index", "-a", f"--prefix={(folder / name).resolve()}/")
    (folder / "work/.tools").symlink_to(ROOT / ".tools")
    (folder / "commit").write_text(git("rev-parse", "HEAD"))
    print(f"work in {folder.resolve()}/work, compare with {folder.resolve()}/base")
    return 0


def check(folder):
    clean = folder / "clean"
    if clean.exists():
        shutil.rmtree(clean)
    shutil.copytree(folder / "work", clean, ignore=LEAVE, symlinks=True)
    return full_check(clean)


def files(folder):
    """Relative paths of everything that belongs into the repository."""
    found = set()
    for path in folder.rglob("*"):
        parts = path.relative_to(folder).parts
        if path.is_file() and not LEAVE("", parts):
            found.add(Path(*parts))
    return found


def changes(base, clean):
    """(to copy, to delete)"""
    old, new = files(base), files(clean)
    return sorted(p for p in new if p not in old or not filecmp.cmp(base / p, clean / p, shallow=False)), sorted(old - new)


def land(folder):
    clean = folder / "clean"
    if not (clean / "check.log").read_text().rstrip().endswith("\nexit 0"):
        raise SystemExit("the check did not pass")
    if any(changes(clean, folder / "work")):
        raise SystemExit("work/ changed after the check")
    copy, delete = changes(folder / "base", clean)
    touched = [str(p) for p in copy + delete]
    done = (folder / "commit").read_text()
    since = set(git("diff", "--name-only", done).splitlines()) | set(git("ls-files", "-o", "--exclude-standard").splitlines())
    clash = sorted(since & set(touched))
    if clash:
        raise SystemExit("changed in the repository since start, merge by hand: " + ", ".join(clash[:10]))
    for path in copy:
        (ROOT / path).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(clean / path, ROOT / path)
    for path in delete:
        (ROOT / path).unlink()
    if touched:
        git("add", "-A", "--", *touched)
    print(f"{len(copy)} files copied, {len(delete)} deleted")
    return finish(clean)


def finish(folder):
    log = (folder / "check.log").read_text()
    if not log.rstrip().endswith("\nexit 0"):
        raise SystemExit("the check did not pass")
    path = ROOT / "TEST_REPORT.md"
    path.write_text(with_numbers(path.read_text(encoding="utf-8"), *counts(log)), encoding="utf-8")
    for script in (("tasks.py", "generate"), ("build_dashboard.py",)):
        run(sys.executable, f"tools/studio/{script[0]}", *script[1:], check=True, stdout=subprocess.DEVNULL)
    run("git", "add", "TEST_REPORT.md", "TASK_STATUS.md", "dashboard", "studio", check=True)
    run("git", "diff", "--cached", "--stat=80")
    return 0


if __name__ == "__main__":
    ACTIONS = {"start": start, "check": check, "land": land, "verify": verify, "finish": finish}
    if len(sys.argv) != 3 or sys.argv[1] not in ACTIONS:
        raise SystemExit(__doc__)
    sys.exit(ACTIONS[sys.argv[1]](Path(sys.argv[2])))
