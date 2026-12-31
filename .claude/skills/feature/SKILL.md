---
name: feature
description: Build, review and commit one feature of REDLINE JAPAN with little usage. Use for every task from TASK_STATUS.md that changes code, models or data.
---

# One feature from task to commit

`F` is a new folder in the scratchpad. Nothing is changed in the repository before step 5.

1. **Task.** `grep <id> TASK_STATUS.md`, read only the files it names. Cut it down to one result that can be seen or tested.
2. **Copy.** `tools/studio/ship.py start $F`.
3. **Build.** One specialised agent, brief below. Its model comes from its role; do not raise it without a reason.
4. **Prove.** Together: `ship.py check $F` in the background and a fresh reviewer who sees `$F/base` and `$F/work`.
   Rejected: fix in `$F/work`, then `check` again and a second look at diff and findings only.
5. **Land.** `ship.py land $F`, then in one call: rows in `TEST_REPORT.md` and `KNOWN_ISSUES.md`, evidence in `studio/tasks.json`, lines in
   `studio/events.jsonl` (`log_event.py`), pictures in `docs/screenshots` with `index.json`, `ship.py finish $F/clean`, studio tool tests, commit, push,
   numbers in the pull request.
6. **Tell the owner** once, with pictures if there is something to see: what is new, what was tested, what is open, what comes next.

## Brief for the builder (under 300 words)

* Goal in one sentence, and what the player sees of it.
* Work folder `$F/work`, base `$F/base`, scratch folder; not the repository, no commits, no agents, no foreign processes.
* Files to read first, with line ranges. Files that may change.
* Acceptance: numbers, budgets, what must stay the same.
* Known pitfalls of this area.
* Checks to run: only the affected specs and scenarios. Long ones with `tools/studio/job.sh`, never more than 4 minutes in one call.
* Report in at most 200 words: changed, measured, open, not run.

## Brief for the reviewer (under 200 words)

* `$F/base`, `$F/work`, the claims to test, the risks you see yourself. Own numbers, planted faults for every new check.
* Verdict first, findings with place and way to reproduce, what was not checked. At most 300 words.
