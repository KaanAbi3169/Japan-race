# Headless smoke test

**Headless stand-in, NOT RUN IN STUDIO, not a device test.** A pass here must never be reported as a Studio or phone
test. It only shows that the real server and client scripts run together without errors against our own model of the
Roblox API, and that the car behaves as the offline simulation says.

## Run

```
tests/headless/run.sh                       # everything
tests/headless/run.sh boot "server rules"   # some scenarios
tests/headless/mutations.py                 # does it still notice planted mistakes?
```

Needs python3, `rojo` and `luau` (the last two from `tools/setup.sh`), nothing else. Exit code 0 = pass.

| Line | Meaning |
|---|---|
| `ok` / `FAIL` | one assertion, with the measured value |
| `[phone] ERROR src/...:120: ...` | a script error on that machine; the line number is the one in `src` |
| `[phone] WARNING ...` | the game caught the error itself and logged it |
| `note` | an estimate that a person should look at (text widths); never fails |
| `FAILED ...` | list of all failures, just before `RESULT` |
| `stand-in: ... is not modelled` | the game uses API that is missing here: extend the stand-in, the game may be right |

Scenarios are in `tests/headless/smoke.luau`. Time is simulated, so results do not depend on the speed of the machine.

## How it works

* `build.py` reads `default.project.json` and `.tools/globalTypes.d.luau` and writes `build/headless/`. Every module
  runs unchanged, except that `.Magnitude`, `.Unit` and method calls on `Vector3` go through helpers, because
  `Vector3` is the native vector of the `luau` command line.
* Server and clients have separate instances, module state and clocks. The network copies arguments, delays them,
  and drops or reorders unreliable events.
* An unknown class, member or enum item, a wrong type, a read-only property or a server call on a client raises an
  error. A method that is known but not modelled raises an error too; there are no silent default results.
* `mutations.py` plants typical mistakes one by one in a temporary copy. `STALE` means the text it wants to change
  is gone from `src`: adapt the entry.

To support a new class: run `tests/headless/api_facts.py Full-API-Dump.json` (needs lune and the dump named in the
script), then add the behaviour of its methods to `Services.luau`.

To test another copy of the source: `HEADLESS_ROOT=/path HEADLESS_NAME=copy tests/headless/run.sh`.

## What is approximated

* Contacts: sample points on the car body against exact boxes, wedges and cylinders; one friction and elasticity for
  everything; another player's car acts as a moving wall. Mesh parts count as their bounding box.
* Streaming of terrain (late, removed, pause) only in the scenarios that ask for it, with an assumed rate and region size
  (`Streaming.luau`); parts never leave. No bandwidth limit, engine-side interpolation or memory limit.
* Text widths are estimated; safe area insets of the phone are assumed values.
* Network ownership and `ReceiveAge` follow the documentation. How the engine resolves a server teleport of a car
  owned by a client is not proven here.

## What it cannot tell

Frame rate, memory, load time, how anything looks or sounds, real touch feel, whether Roblox grants EditableMesh to
the published game, real engine contacts and any difference between the documentation and the engine. Those need
Studio or a phone: `docs/STUDIO_TEST_PLAN.md`.
