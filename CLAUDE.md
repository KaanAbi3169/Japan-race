# REDLINE: JAPAN - working agreement

Read `ARCHITECTURE.md` first (layers, units, contracts), then `TASK_STATUS.md` for what is open.

* Toolchain: `tools/setup.sh` once, then `tools/check.sh` before every commit (types, format, lint, build, tests).
* Pure packages must run in the plain `luau` CLI: `luau tests/<name>.spec.luau`.
* Format with `stylua src tests benchmarks`. Files `PascalCase.luau`, `--!strict`, tabs.
* Roblox APIs: verify against https://create.roblox.com/docs (append `.md` to any docs page) or `.tools/globalTypes.d.luau`.
* Fictional brands only. No real car names, logos or copied designs. No invented asset IDs or test results.
* Roblox Studio cannot run in the cloud container. Anything not executed in Studio is marked "NOT RUN IN STUDIO".
* Never publish to Roblox, buy anything or commit credentials without the owner's explicit approval.
* The person who wrote a module does not accept it; another agent reviews it.
* Code, docs and identifiers are English; player-facing text goes through localisation keys.
