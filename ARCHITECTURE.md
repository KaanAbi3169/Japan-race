# REDLINE: JAPAN - Architecture

Status: binding contract for all modules. Change it only through the Chief Software Architect role.

## 1. Layers

```
 src/client  src/server            Roblox adapters + presentation (may use Roblox APIs)
        \     /
      src/roblox                   shared Roblox adapters: chassis, meshes, world building (may use Roblox APIs)
          |
      src/network                  wire formats + validation (pure)
          |
      src/profile  src/race        player save data and workshop, race referee (pure)
          |
 src/vehicles  src/damage  src/world   domain packages (pure Luau, SI units)
          \      |      /
            src/physics             vehicle simulation (pure)
                 |
        src/core   src/shared       runtime services, units (pure)
```

* Dependencies point downwards only, skipping layers is allowed. No cycles. `src/roblox` never requires client or server.
* **Pure** = runs unmodified in the plain `luau` CLI. No `game`, `Instance`, `Vector3`, `task`, `RunService`.
* Files that touch Roblox live only in `src/client`, `src/server` and `src/roblox` (shared Roblox helpers).
* `--!strict` everywhere. Requires use relative string paths (`require("../physics/Types")`), which resolve
  identically in the CLI and in Roblox because `default.project.json` keeps the pure packages siblings under
  `ReplicatedStorage.Redline`.

## 2. Units and frames

SI everywhere in pure code. `src/shared/Units.luau` is the only conversion point (1 stud = 0.28 m,
1 RMU = 21.952 kg). `workspace.Gravity` = `Units.ROBLOX_GRAVITY` (35.02).
Frame: +X right, +Y up, **-Z forward** (Roblox convention). Wheels: 1 FL, 2 FR, 3 RL, 4 RR.
Signs: steer +1 = right; heading and yaw positive = left (counter-clockwise from above).
Vectors are the Luau `vector` primitive (identical to `Vector3` at runtime in Roblox).

## 3. Simulation model

`Vehicle.step(sim, body, controls, query, env, dt) -> (force, torque)` returns the mean wrench for one host step.
Internally the body runs at >= 240 Hz and tires/drivetrain at 960 Hz, so results do not depend on frame rate.
It is deterministic and holds all state in `sim` - compatible with both networking modes below.

## 3a. Worlds

`src/world/World.luau` is the only door to a map. One server runs exactly one world: `district` (the game) or `proving_ground`
(tests and measuring), chosen by the workspace attribute `World`. The server names it on the remotes folder; server and client
build the same world from the id, so no map data is sent.

* Pavement consists of flat facets for the engine. Wheels touch the exact surface: parts carry a smooth id, and
  `World.newRefine` returns the analytic road height behind a facet.
* `src/world/ground` shapes the terrain below the roads and computes voxels. `src/roblox/TerrainBuilder` writes them into the
  engine a few chunks per frame, the surroundings of the garage first.
* Races come from `Events.list(world)`. The reference times of the district are printed by `tools/world/race_times.luau`.

## 4. Networking

| Mode | How | Status |
|---|---|---|
| A. Network ownership (default) | Driver's client owns the chassis and simulates; server validates plausibility | used now |
| B. Server authority | `Workspace.AuthorityMode = Server`, simulation in `RunService:BindToSimulation` | evaluated in Studio later |

Economy, checkpoints, results, ownership and persistent damage are always decided by the server.

### Opponents

`src/server/Opponents.luau` fills free places on a grid with cars driven by `src/world/racing_ai`. They are cars like those
of the players (`ChassisBuilder`, `ChassisAdapter`, `CarDamage`, `Race`) without `OwnerUserId`; the server owns and
simulates them at 60 Hz. See `docs/world-design/racing-ai.md`.

### Traffic

* `src/world/traffic` is pure: the server steps it at 10 Hz (`src/server/TrafficHost.luau`) and sends every player a
  snapshot of the vehicles around him over an unreliable remote. Signals and barriers follow from the shared clock alone.
* Untouched vehicles are not in the server's workspace. `src/client/TrafficLoop.luau` moves solid, anchored copies 0.2 s
  behind the server.
* **What the driver sees decides.** Just before the own car touches a copy, the copy becomes a loose body with mass, and
  the client reports id and pose. The server checks that the car touches the vehicle there while one moves against the other and
  that nobody else stands in it (`src/network/TrafficReport.luau`), takes the vehicle out of the simulation and spawns a
  wreck, which replaces the copy as soon as its parts have arrived. A vehicle the server itself sees overlapping a car for
  0.3 s becomes a wreck in the same way: the fallback for a client that reports nothing.
* The driver's machine moves his wreck for 5 s at most, and only while nobody else is within 8 m. Until then
  `src/network/WreckGuard.luau` pays its motion from a credit; what no push explains puts the wreck back and gives it to
  the server.
* Streets of an event are closed from the first entry on its waiting list until the race is over. For 30 s after a list
  broke up a new one closes them only from the grid on, so nobody can keep them closed.
* Poles and housings of signals and crossings are server parts; lenses, barrier arms and the train are local parts that
  follow the shared clock (`src/client/traffic/SignalView.luau`).

### Route guidance

`src/world/Navigator.luau` is pure: one per place, costs worked out once over lanes and links, then asked with position
and heading. `src/client/RouteGuide.luau` keeps the chosen place on the device; the server does not know it. A race has
priority on map and text line.

### Weather

`src/world/Weather.luau` computes hour, light, rain and water film from a seed and the shared time alone. The server names
the seed once, after that nothing is sent. The same state goes to the tires (`ChassisAdapter.weather`) and to the picture
(`src/client/weather`), so a road that is wet for the tires never looks dry. The proving ground stays dry.

### Police

`src/world/emergency` holds the rules (pure), `src/server/PoliceHost.luau` runs them in the district before each snapshot of the
traffic. Units are vehicles of the traffic to everybody else (`TrafficHost.units`, kind `police_car`): same snapshots, same
crash report, same wrecks, but every player only gets those he can see or hear. Whoever moves a player's car does it through
`GameServer.place` and says whether the player asked for it; that settles an open case. Edges closed
for a race (`TrafficHost.close`) are closed for units too (`TrafficHost.barriers`). Fines are taken in
`GameServer.charge` alone. Details and limits: `POLICE_SYSTEM.md`.

## 5. Condition / damage contract

`Types.Condition` is the ONLY channel from damage and wear into physics. `src/damage` writes it, `src/physics` reads it.
Impacts are described by `Damage.Impact` (SI, body frame); visual deformation is derived from the same compact record.

## 6. Mesh data contract (`src/roblox/meshes/<vehicle>/`)

Blender exports GLB for the regular import path and also chunked Luau modules so a car can be shown in Studio
through `EditableMesh` without any uploaded asset.

* Frame: X right, Y up, -Z forward, metres. Origin: ground plane, midway between the axles.
* `init.luau` returns `{ version = 1, vehicle = id, parts = { Part... }, wheelRoom = ..., colors = ... }`. The last two are optional:
  `wheelRoom = { front = { { steering angle in rad, m }... }, rear = ... }` limits how far a wheel is **drawn** above its place;
  `colors = { material = { r, g, b } }` replaces the colour of a material for this car.
* Wheels: `wheel_<part>` is one right-hand wheel for all corners, `wheel_front_<part>` and `wheel_rear_<part>` one per axle,
  `wheel_FL_<part>` ... one for a corner. Shared wheels are modelled around their own pivot.
* `Part = { name, material, pivot = {x,y,z}, vertices = n, triangles = n, chunks = { "chunk module name", ... } }`
* Optional `eye = { x, y, z }`: eye of the driver, metres in this frame; the cockpit camera sits there (`CameraRig.luau`).
* Optional `cockpit = { { part, source, axis = {x,y,z}, rest, stop, zero, full }, ... }` (also in the JSON manifest): the parts that move in
  the own car's cockpit view. `part` turns about `axis` (unit) through its `pivot` (right-handed, rad) from `rest` at the value `zero` to
  `stop` at the value `full`, clamped. Parts are modelled at `rest`. `source`: `rpm`, `speed` (km/h), `boost` (bar), `coolant` (degC),
  `throttle`, `brake`, `clutch` (0..1), `steer` (rad at the front wheels, + right). For `steer` the axis is the column, towards the driver, the
  angle is `stop * value * Cockpit.STEERING_RATIO` (`stop` = -1: clockwise in a right turn) and is not clamped. Names: `steering_wheel*`,
  `cockpit_*`. A car without the table has nothing that moves.
* Every chunk module returns a base64 string (< 190 000 characters). Concatenated and decoded they form, little-endian:
  `positions i16*3` (unit 0.1 mm, relative to pivot), `normals i8*3` (/127), `uvs u16*2` (/65535), `indices u16*3` (0-based). A part reaches at most 3.27 m from its pivot.
  Blocks are stored one after another in that order, each block covering all vertices / triangles.
* Limits: <= 20 000 triangles and <= 60 000 vertices per part (EditableMesh limit).
* Materials: `paint, glass, black_trim, chrome, rubber, rim, brake_disc, caliper, light_front, light_rear, light_indicator,
  interior_dark, interior_accent, seat_fabric, metal_dark, plate`.

Civilian vehicles and the police car use the same format in `src/roblox/traffic_meshes/<kind>/` (from
`tools/blender/traffic.py`), one part per role (`paint, glass, dark, cargo, wheel, ...`); `wheel` is one pair of rims for
an axle. Their manifest may carry `scale = n`: positions and pivots are stored n times smaller (the bus).

## 7. Quality rules

* A test must be able to fail: assert against hand calculations or physical invariants, not against current output.
* Data and code are separate: new vehicles, brands, surfaces and parts are data.
* Values from simulation are `source = "simulated"`, from in-game runs `source = "measured"`. Never mix them.
* Nothing is called "accepted" until a reviewer who did not write it has checked it.
