# REDLINE: JAPAN - working agreement

Read `ARCHITECTURE.md` first (layers, units, contracts), then your task only (`grep <id> TASK_STATUS.md`).

* Toolchain: `tools/setup.sh` once, then `tools/check.sh` before every commit (types, format, lint, build, tests).
* Pure packages must run in the plain `luau` CLI: `luau tests/<name>.spec.luau`.
* Format with `stylua src tests benchmarks`. Files `PascalCase.luau`, `--!strict`, tabs.
* Roblox APIs: verify against https://create.roblox.com/docs (append `.md` to any docs page) or `.tools/globalTypes.d.luau`.
* Fictional brands only. No real car names, logos or copied designs. No invented asset IDs or test results.
* Roblox Studio cannot run in the cloud container. Anything not executed in Studio is marked "NOT RUN IN STUDIO".
* Never publish to Roblox, buy anything or commit credentials without the owner's explicit approval.
* The person who wrote a module does not accept it; another agent reviews it.
* Code, docs and identifiers are English; player-facing text goes through localisation keys.

## Saving usage

Measured on 2026-12-30: 80 % of the cost is reading context, and 62 % of all context written was a long conversation loaded again
after a pause. So:

* At most two agents at a time, one that builds and one that reviews. Finish and commit a feature before the next one starts.
* Always a specialised agent (starts at about 10 000 tokens), never a general one (110 000).
* A paused or finished agent is resumed only within an hour and for a small fix. Otherwise start a fresh one with a short brief:
  goal, files, acceptance, known pitfalls. What the next one must know belongs into the document of the feature, not into chat.
* One full review per feature. Fixes afterwards need a test for each finding; the second review sees only the diff and the findings.
  Reviews of documents, data and follow-ups run on a smaller model; physics, network, saving and money do not.
* Work in batches: several commands in one call, output cut with `grep`, `tail` or `cut`, long files read in parts.
* `tools/studio/ship.py verify <folder>` and `finish <folder>` replace the manual steps before a commit. Run only the affected specs
  and scenarios while working, the full check once before the commit.
