# Damage specification

Package `src/damage` (pure Luau, SI, body frame +X right, +Y up, -Z forward, origin = centre of mass).
It is an **energy-based approximation with 20 zones, not a soft-body or finite-element simulation**.
Status: covered by offline tests against the simulated proving ground. NOT RUN IN STUDIO. Independently reviewed:
"accept with conditions"; the findings are fixed, the fixes themselves have not been re-reviewed.

## Modules

| Module | Purpose |
|---|---|
| `Types` | `Impact`, `DamageState` (numbers only, versioned), names and indices of zones, parts, components |
| `Settings` | frozen presets off / visual / reduced / full |
| `Profile` | zone boxes, wheels, mass properties from a `VehicleSpec` |
| `ImpactAnalysis` | contact merging, energy, crush depth |
| `DamageModel` | `apply(state, profile, impact, settings)` |
| `Failure` | `tick(state, telemetry, dt, profile, settings)` and effect levels |
| `State` | `new`, `clone`, `sanitize`, `toCondition`, `aero` |
| `Deformation` | `mesh(shape, mesh, origin)`: bent copy of a mesh, see `docs/vehicle-design/deformation.md` |
| `Codec` | binary replication / persistence format |
| `Repair` | `estimate`, `total`, `apply` |

## Host integration

1. For every contact, call `ImpactAnalysis.add` with the velocity of the car's contact point relative to the other
   object **before** the solver reacted. Velocities read after a Roblox `Touched` event are often already resolved
   and would underestimate the crash; the adapter has to keep the previous step's body state.
   Set `otherMass` to `ImpactAnalysis.contactMass(mass, inertia, position, normal)` of the **other** body, with position
   and normal in that body's own frame relative to its centre of mass (`math.huge` for static objects). Always set
   `otherId`: only contacts with an id can be recognised as continuing.
2. Every step, call `flush(merger, now)` and `DamageModel.apply` each result. Damage appears up to 0.1 s after contact.
3. Every step, call `Failure.tick`, then `State.toCondition(state, sim.condition, settings)`.
4. Clients show the dents: `Deformation.guard(profile, lamps)`, `Deformation.shape(guard, dents)`, then `Deformation.mesh` with
   `profile.meshOrigin` (`bodyPoint = meshPoint + profile.meshOrigin`).

The server decides persistent damage (ARCHITECTURE section 4). It passes the same `Settings` preset for all cars in a
session; there is no per-player parameter.

## Impact

    r = contact point, n = unit normal into the car, v = relative velocity of the contact point
    v_n  = -v . n
    1/m' = 1/m + (r x n) . I^-1 (r x n) + 1/m_other
    e    = (0.05 + 0.4 exp(-v_n / 4)) * material        (0.36 at 1 m/s, 0.06 at 14 m/s)
    J    = m' (1 + e) v_n
    E    = 1/2 m' v_n^2 (1 - e^2),   E_car = E * share
    scrape = min(J_t (v_t - J_t / 2 m'_t), 1/2 v . K^-1 v - 1/2 m' v_n^2),   J_t = min(mu J, m'_t v_t)
    1/m_other = 1/M + (r2 x n) . I2^-1 (r2 x n)         (contactMass)

`K` is the 3x3 mobility of the contact point; `1/2 v . K^-1 v` is all the energy that stopping the contact can release, so
normal and scrape energy never exceed it. Both cars of a collision see the same `m'` and therefore the same impulse.

`share` is 1 for a wall and 0.5 for another vehicle (equal stiffness). `scrapeEnergy` measured by the host always replaces
the estimate; it is limited to 1 MJ but not checked against the bound above. It is the better source for long slides.

**Merging.** Contacts with the same `otherId` (or without ids: normals within 45 deg) inside 0.1 s of the first contact
are one impact: highest closing speed, speed-weighted position and normal, summed measured scrape energy. The window is
about one crash pulse and is not extended, so continuous sliding is released in pieces.

A contact that continues with the same id (gaps up to 0.1 s) only adds the energy beyond the closing speed at the end of
the previous window, so a 0.35 s pulse gives the same crush as a short one, while a new push during the contact counts.
Its scrape estimate uses the lowest closing speed of the window. At most 16 collisions are open at a time; a stronger
one replaces the weakest.

**Kerbs.** A car rolls over a kerb instead of stopping at it. The absorbed energy is limited to 12 x static wheel load
(the simulation's own suspension limit) x step height; the height is the contact height above ground, 0.05..0.2 m. For the
Yoiyami RS and 0.12 m that is 4.6 kJ, reached below 15 km/h in a straight strike: damper 76 %, a puncture (0.22/s) and
2.3 deg of toe at any higher speed. Kerbs hit the first wheel in line, never tear it off in one strike, and their delta-v
effects are scaled by the 10 % body share.

**Thresholds.** Closing speed below 0.9 m/s (kerb 2.5, floor and any upward normal at least 2, tire wall and props
1.5) or energy below 150 J causes no crush; below 200 J of scraping the impact is ignored.

## Crush

CRASH3 assumes force linear in crush, equivalent to a linear relation between barrier speed and crush:

    v_b = sqrt(2 E_car / (m w)),   C = (v_b - b0) / b1,  capped

`w` (0.25..1) is the loaded share of the face: a pole goes in deeper than a wall. Coefficients are blended with the squared
normal components. The contact patch is a line across the face; within 9 deg of flat (roof, floor) it is a square and it
blends in between, up to 30 deg, so tiny tilts do not change the result.

| Face | b0 m/s | b1 1/s | cap m | Rationale |
|---|---|---|---|---|
| front | 2.2 | 26 | 1.1 | no structural crush below ~8 km/h; 50 km/h wall gives 0.45 m |
| rear | 2.0 | 24 | 1.0 | slightly softer than the front |
| left/right | 1.0 | 21 | 0.55 | no crumple zone, limited by the cabin |
| top | 1.0 | 24 | 0.40 | pillars |
| bottom | 1.5 | 35 | 0.20 | stiff floor, little room |

These are game tuning values with plausible magnitudes, **not** measured data of a car or taken from a crash database.
Outer panels yield from 0.6 m/s with 60 % of the depth, whichever is larger, so parking bumps show only on panels.

Reference results (Yoiyami RS, rigid wall, square, simulated by this model):

| km/h | E kJ | crush m | radiator | engine |
|---|---|---|---|---|
| 10 | 5 | 0.02 (bumper 0.05) | 100 % | 100 % |
| 30 | 45 | 0.23 | 58 % | 100 % |
| 50 | 126 | 0.45 | 0 % | 87 % |
| 80 | 323 | 0.77 | 0 % | 13 % |

## Distribution

* Zone crush = depth x directional sensitivity x `exp(-(d / 0.35 m)^2)`; `d` is the distance between the zone box and
  the volume swept by the contact. Repeated hits add as squares (energy is additive), limited per zone.
* Components lose `smoothstep(clearance, destroyed, crush)`. Clearances behind the front: radiator 0.10, turbo 0.22,
  engine 0.32, gearbox 0.55, clutch 0.60 m; this is the protection order. `VehicleSpec.enginePosition = "mid" | "rear"` (nil =
  front, option `engineBay` overrides it) moves the powertrain behind the rear end (mid: 0.2 m deeper).
* Loss per hit = max(increase of accumulated loss, loss of this hit alone), so a new radiator behind a crushed nose is
  not invulnerable.
* Wheels take the crush that remains after the standoff to the wheel, minus 2 cm of tire compliance: toe, camber,
  brake, damper, leak; torn off above 0.40 m. A push ahead of the hub steers the wheel with the push, end-on hits give
  toe-out at the front and toe-in at the rear. Limits 8 deg toe, 11.5 deg camber. An opposite hit never straightens a bent wheel.
* Kerbs act on wheels; only 10 % of the crush and of the shock reaches the body.
* Parts: looseness from 0; at 0.5 hanging, at 1 detached (reported once by `apply`).
* Aero efficiency is derived from panels and parts, so repairing the body restores it.

`apply` is deterministic and monotone: no stored damage value improves through an impact. The dent list is the exception
by design: it keeps the 12 most significant dents (depth x radius^2), so a small one may be dropped.

## Progressive failure (rates per second, full mode)

| Effect | Rate |
|---|---|
| coolant leak | 0.025 x (1 - radiator)^1.5, 20 % when cold, 100 % at 105 degC |
| boiling | 0.006 from 5 to 25 K above the overheat limit |
| overheated engine | 0.012 x ((T - limit) / 25 K)^2 |
| over-revving | 0.08 at 10 % above 1.02 x limiter speed; the limiter itself is safe |
| tire | stored leak rate; worn-through tire 0.05 |

`condition.radiator = radiator health x coolant`. Rates are compressed for gameplay (a real leak usually takes longer).
Effects: `steam`, `smoke`, `fire`, each 0..1. Fire needs a nearly destroyed **and** overheated engine, is a presentation
level only and never causes damage or refers to occupants.

## Deformation

Each dent presses the surface in along its direction and folds it behind the contact. Cabin and wheels stay free. Dents
are stored on the codec grid, so all clients deform identically. Details: `docs/vehicle-design/deformation.md`.

## Codec

109 bytes + 11 per dent, at most 241. Layout in `Codec.luau`. Round-trip error is at most half a step: zones 2.5 mm,
health / coolant / inflation 1/131070, other levels 1/510, angles 5e-6 rad, dents lossless. CRC-16 detects accidental corruption; it is **not** a
signature, so a server must never accept a state from a client. `decode` returns `nil, reason` and does not raise.

`dentsToText` writes only the dents, 22 hex characters each, for the attribute that every client reads.

## Repair

`estimate` lists jobs (`component:radiator`, `tire:3`, `body:frontLeft`, ...) with severity, parts, labour minutes and a
cost factor (fraction of the car's value). Effort is `min(1, severity / 0.6)^0.7`; above 0.6 the part is replaced (frame,
paint and alignment are always repaired). Concavity makes split repairs at least as expensive as one repair, replacements
cannot be done in part, and partly repaired dents are rounded up until their panel is finished.
`isWriteOff` is true when the full repair costs more than the car's value; bills are not capped. The most a car can cost
with the current balancing is 1.38 times its value.
`frameHistory` survives every repair and should lower the resale value. Costs and minutes are first balancing values.

## Modes

| Mode | Body | Mechanical | Health floor | Wheels tear off | Progressive |
|---|---|---|---|---|---|
| off | no | no | - | no | no |
| visual | yes | no | - | no | no |
| reduced | yes | 50 % | 0.35 | no | yes |
| full | yes | 100 % | 0 | yes | yes |

## Known limits

* No soft body, no crash pulse over time, no buckling, no penetration of objects between zones.
* Stiffness of the other car is unknown; vehicle energy is always split 50:50.
* The server finds the wheels that touched a kerb (`src/roblox/KerbContact.luau`); each of them takes its own hit.
* Many small hits crush less than one hit of the same total energy, because each has to exceed the elastic threshold.
* One dent list for all surfaces: dents move nearby vertices on either side of a panel and cannot tear metal.
* `VehicleSpec` has no overhangs or tank position: overhangs are assumed symmetric,
  fuel leaks are not modelled.
* Aero loss is halved in reduced mode, but has no separate floor.
* The health floor of the reduced mode does not cover tire pressure: tires can still go flat.
* Frame damage affects repair and value only; there is no frame field in `Types.Condition`.
* A detached door, hood or bumper does not change mass or centre of mass.
* Suspension links are not modelled separately from the damper and the wheel angles.
