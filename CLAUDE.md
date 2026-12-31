# REDLINE: JAPAN - working agreement

Read `ARCHITECTURE.md` first (layers, units, contracts), then your task only (`grep <id> TASK_STATUS.md`).

* Toolchain: `tools/setup.sh` once, then `tools/check.sh` before every commit (types, format, lint, build, tests).
  Only documents, records, pictures or `tools/studio` changed: `tools/check.sh light` and the studio tool tests are enough, CI runs everything.
* Pure packages must run in the plain `luau` CLI: `luau tests/<name>.spec.luau`.
* Format with `stylua src tests benchmarks`. Files `PascalCase.luau`, `--!strict`, tabs.
* Roblox APIs: verify against https://create.roblox.com/docs (append `.md` to any docs page) or `.tools/globalTypes.d.luau`.
* Fictional brands only. No real car names, logos or copied designs. No invented asset IDs or test results.
* Roblox Studio cannot run in the cloud container. Anything not executed in Studio is marked "NOT RUN IN STUDIO".
* Never publish to Roblox, buy anything or commit credentials without the owner's explicit approval.
* The person who wrote a module does not accept it; another agent reviews it.
* Code, docs and identifiers are English; player-facing text goes through localisation keys.

## Saving usage

Measured on 2026-12-31 (one day, seven car bodies): the building agents used 80 %, the reviewers 10 %, the main session 10 %. 72 % of all
context the agents wrote came from 60 waits of more than 5 minutes: after 5 minutes an agent pays for its whole context again. So:

* **No agent waits longer than 4 minutes in one call.** `tools/studio/job.sh start|wait`. Full checks run in the main session.
* **One feature, three commands:** `tools/studio/ship.py start|check|land <folder>`. Steps and brief: skill `feature`.
* **Model by tier** (`tier` in `studio/agents.json`, written into `.claude/agents` by `generate_agents.py`):
  * `deep`, the model of the main session: physics, network, saving, money, security, architecture and the reviewers of these and of geometry.
  * `standard`, Sonnet with medium effort: everything else that builds: 3D, world, interface, sound, content, tools.
  * `small`, Haiku: records, lists, summaries.
  * A standard agent whose work is rejected twice for the same reason is replaced by a deep one (`model: opus`). Never lower the reviewer to save.
* At most two agents at a time, one builds and one reviews. Always a specialised agent, never a general one.
* Small jobs: one agent, one thing, at most about 60 calls. More than two cars or systems: split, with a commit in between.
* A finished agent is resumed only within an hour, for a small fix and with a context below 100 000 tokens. Otherwise a fresh one.
* One full review per feature. The second look sees only the diff and the findings. Every finding a tool could have caught becomes a check.
* Several commands in one call, output cut with `grep`, `tail` or `cut`, long files in parts, pictures as one small sheet.
* Records (tests, events, pictures, dashboard, pull request) once per feature, not per step. No status messages without news.
