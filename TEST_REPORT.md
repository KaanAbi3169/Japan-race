# Test report

Only results of commands that were actually run. **Nothing has been executed in Roblox Studio, on a phone, or on a console.**
A pass below means the pure Luau code behaves as tested in the plain `luau` CLI, or that the place file builds and type-checks.

## Full check of commit f336b94, 2026-12-25

`tools/check.sh` in a clean export of the commit (cloud container, Linux): all stages passed in 42 s.

| Stage | Result |
|---|---|
| Types of pure packages, format, lint | passed |
| Rojo build and type check against the Roblox API definitions | passed |

| Package | Passed | Failed |
|---|---|---|
| core | 100 | 0 |
| damage | 62 | 0 |
| network | 20 | 0 |
| physics | 64 | 0 |
| profile | 36 | 0 |
| race | 7 | 0 |
| vehicles | 133 | 0 |
| world | 30 | 0 |
| **Total** | **452** | **0** |

GitHub Actions ran the same script successfully for commit d8db5a2. Later commits: see the Actions tab.

## Simulated performance of the first car

Tsurugane Setsuna RS on the virtual proving ground (`tests/vehicles_performance.spec.luau`). These are simulated values, not measurements in the game.

| 0-100 km/h | Top speed | 100-0 km/h | Lateral grip |
|---|---|---|---|
| 6.22 s | 269 km/h | 39.1 m | 0.93 g |

## Independent reviews

| Subject | Verdict | Covers |
|---|---|---|
| Architecture (T-00-02) | accepted | document against code |
| Core (T-01-01) | accepted | offline only |
| Damage (T-03-01) | accepted by its reviewer | offline only; the task waits for the physics task it depends on |
| Physics (T-02-01 and following) | re-review running | |
| Vehicles (T-04-01 and following) | review running | |
| Roblox runtime (T-02-09), security | accepted with conditions | 5 high and 7 medium findings, being fixed |
| Roblox runtime (T-02-09), API use | accepted with conditions | 4 findings block the first phone test, being fixed |
| Profile, workshop, race | review running | |

## Not tested

* Everything that needs the engine: contacts, suspension on real parts, network ownership, streaming, touch controls, data stores, frame rate, memory. The plan is in `docs/STUDIO_TEST_PLAN.md`.
* Several players at once.
* Profiles, workshop and race rules are not wired into the game server yet.
