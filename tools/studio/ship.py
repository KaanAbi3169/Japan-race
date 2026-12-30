#!/usr/bin/env python3
"""Checks and records the staged state with little output.

  ship.py verify <folder>    clean export of the git index into <folder> (must be new), full check there, short result
  ship.py finish <folder>    after a passed check: numbers of TEST_REPORT.md, TASK_STATUS.md, dashboard; stages them
"""
import collections
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from common import ROOT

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
    (folder / ".tools").symlink_to(ROOT / ".tools")
    done = run("tools/check.sh", cwd=folder, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    (folder / "check.log").write_text(f"{done.stdout}\nexit {done.returncode}\n")
    unit, headless = counts(done.stdout)
    print(f"exit {done.returncode}, {sum(unit.values())} unit tests, {headless} headless checks passed")
    if done.returncode:
        problems = [line for line in done.stdout.splitlines() if not line.startswith("PASS")]
        print("\n".join(line[:240] for line in problems[-30:]))
    return done.returncode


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
    if len(sys.argv) != 3 or sys.argv[1] not in ("verify", "finish"):
        raise SystemExit(__doc__)
    sys.exit({"verify": verify, "finish": finish}[sys.argv[1]](Path(sys.argv[2])))
