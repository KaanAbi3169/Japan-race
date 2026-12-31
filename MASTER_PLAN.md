# Master plan

Order and exit criteria. Live state: `TASK_STATUS.md` and `dashboard/index.html`. Rules for code: `ARCHITECTURE.md`.

## Goal

A drivable car on a believable road first, breadth later. The vertical slice (phase 7) decides whether the rest is built:
one car, one district, traffic, police, one race and the loop drive, earn, repair, tune.

## Phases

| Phase | Result a player or developer can see | Exit |
|---|---|---|
| 0 Infrastructure | One command checks everything; CI and dry-run publish work | Green run on GitHub |
| 1 Core | Client and server start with typed services | Boot in Studio without error |
| 2 Physics and test centre | Car drives on the proving ground with telemetry | Gate 2 |
| 3 Damage | Crash, diagnose, repair | Gate 3 |
| 4 Vehicle production | Hero car inside and outside, catalog of fictional cars | Gate 1 |
| 5 First district | Connected streets, weather, streaming at top speed | Gate 4 |
| 6 Living world | Traffic, people, police by perception | Gates 5 and 6 |
| 7 Vertical slice | Complete loop with saved progress | Playtest verdict |
| 8 Multiplayer | Several drivers without jitter or duplication | Gate 7 |
| 9 Economy and monetisation | Balanced ledger, optional fair purchases | Audit |
| 10 UI and platforms | Phone, tablet, pad, three languages | Device tests |
| 11 Map expansion | Mountain pass, expressway, port, rural region | Connectivity inspection |
| 12 Story | Career told through driving | Gate 9 |
| 13 Optimisation and audit | Budgets met, policy and security checked | No critical finding |
| 14 Beta and release | Real players, rehearsed rollback, owner approval | Gate 10 |

Phases overlap where the task graph allows it. A gate is passed when all of its tasks in `studio/tasks.json` are accepted.

## How a task moves

planned, ready, in progress, in review, in test, accepted. Work may start on a dependency that is handed over but not
accepted. Acceptance needs evidence, the named reviewer and accepted dependencies; `tools/studio/tasks.py` enforces it.
`waiting` is assigned work paused for a dependency, `blocked` needs a decision or action from outside and says which.

## Decisions

* **Pure Luau simulation with thin Roblox adapters.** Testable without Studio and portable later. Cost: adapters have to be checked separately in Studio.
* **SI units inside, one conversion point.** Formulas can be compared with literature. `src/shared/Units.luau` is the only place that knows studs.
* **The driver's client simulates, the server validates.** Immediate response today. Server authority mode is evaluated in task T-08-03 before competitive play.
* **Cars are built with scripts in Blender.** Repeatable, reviewable and free of unclear licences. Cost: slower than sculpting by hand.
* **Mesh data can live in Luau modules.** A car can be shown in Studio without an upload. Uploaded meshes remain the target for release because editable meshes have tight client memory budgets.
* **Publishing is manual and dry-run by default.** A mistake in automation must not reach players.
* **100 roles, few running agents.** Roles define ownership and review. Four cores and one shared tree limit parallel work to tasks with separate paths.
* **No percentages of completion.** Progress is the count of accepted tasks. Estimates would only look precise.

## Largest risks

| Risk | Early test |
|---|---|
| Physics is too expensive for phones | T-02-13 benchmark, then a real device |
| Behaviour in Studio differs from the simulation | T-02-12 measured session |
| Streaming cannot keep up at 250 km/h | T-05-05 before district detail |
| Scripted modelling does not reach the visual target | Gate 1 inspection before more cars |
| Studio needs a Windows or Mac computer | Owner decision, see `KNOWN_ISSUES.md` |
