# Civilian traffic

State: the simulation core, the wire format and the client interpolation exist and are tested offline. No Roblox part
is connected. NOT RUN IN STUDIO. All behaviour values are judgement, not measurements of real traffic.

Code: `src/world/traffic`. Pure, deterministic, SI units, left-hand traffic.

| Module | Task |
|---|---|
| `Signals` | signals, level crossings and trains as a function of the shared clock |
| `LaneGraph` | lanes and links as numbered segments: speed profile, conflicts, pose on the road |
| `Occupancy` | who is where in this step; players are projected onto the lanes here |
| `Junction` | claims: who may enter a junction |
| `Driver` | following, stopping, passing, lane change, choice of the way |
| `Population` | how many vehicles, where they appear and vanish |
| `Traffic` | world, step, poses, hits, closed roads |
| `TrafficCodec`, `TrafficView` | snapshot for an unreliable event, smooth display on the client |
| `VehicleKinds` | kei car, sedan, van, light truck, short bus, taxi |

## Use

Server, 10 to 20 times per second:

```lua
local world = Traffic.new(net, { seed = 1 })
Traffic.step(world, workspace:GetServerTimeNow(), dt, playerPositions, obstacles)
event:FireClient(player, TrafficCodec.encode(world.time, world.vehicles, position, 400))
```

* `obstacles`: every solid thing on the road that is not traffic: `{ id?, position, velocity, size = (width, height,
  length), heading? }`. Player cars, wrecks. Give the heading; without it a standing car counts as a square.
* `world.vehicles[i]`: `id, kind, colour, position` (road surface, midway between the axles), `heading, pitch, roll,
  speed, brake, indicator` (0 off, 1 left, 2 right). The tables belong to the simulation: read only.
* `world.events`: `hit` with the vehicle, its velocity and the closing velocity. The vehicle has left the simulation.
  Build a physical body from it, pass that body as an obstacle, and call `Traffic.forget(world, id)` when it is
  removed. Until then it counts towards the cap. `Traffic.release(world, id)` does the same on request.
* `Traffic.setClosed(world, edges)`: a race, with the edges of `Route.legs`. `{}` opens all roads.
* Signals and trains need no messages: `Signals.new(net)`, then `aspect`, `barrier` and `train` with the shared time.

Client: `TrafficView.push` on arrival, `TrafficView.update` every frame, then read `view.items` and `view.removed`.

## How a vehicle drives

One step has two phases: all drivers decide on the state before the step, then all move. The result does not depend on
who comes first, except where two vehicles want the same junction in the same step.

| Parameter | Value | Unit |
|---|---|---|
| Speed wanted | 0.86 to 1.06 of the limit, by driver | - |
| Reference lateral acceleration in curves | 2.2, times 0.75 to 1.05 for speed by kind | m/s2 |
| Slowing for curves | 1.4 | m/s2 |
| Time headway | 1.0 to 1.8, by driver | s |
| Gap in a queue | 2 behind traffic, 4.5 behind players | m |
| Acceleration | 0.9 (bus) to 1.8 (taxi) | m/s2 |
| Planned braking | 1.4 to 2.0 by kind | m/s2 |
| Hardest braking | 6 (bus) to 8 (sedan) | m/s2 |
| Braking accepted for a change of signal | 3 | m/s2 |
| Patience at a tie | 4 to 8, by driver | s |

* **Following.** Intelligent Driver Model (Treiber, Hennecke, Helbing 2000), exponent 4. Below it lies a hard bound:
  the speed from which the vehicle still stops behind its leader if that one brakes with 8.5 m/s2.
* **Junctions.** A vehicle needs a claim on its link before the stop line and keeps it until its tail has left the
  link. Conflicting links (paths closer than 2.6 m) are never claimed together. Who gets the claim: signal or
  barrier, then whoever has to leave the closed road of a race, then `Link.rank`, then left before right at equal
  junctions, then who has waited longer. A vehicle that has to give way enters only if it is through 1.5 s before the
  other one arrives.
* **Players at junctions.** Somebody who has to give way waits for every player who is on the way there. Somebody with
  priority goes, unless the player can no longer stop with 5 m/s2.
* **Standing obstacles.** After 3 s behind a parked car the driver looks for a way round: in its lane, or over the
  opposite lane if that is free for the whole time. The stretch is booked, so oncoming traffic waits.
  On the bypass it changes lanes, also right before a junction. In an alley there is no room, and it waits.
* **Parked or waiting?** An obstacle without `id` is a wreck and counts at once. A car with an `id` within 15 m of the
  stop line counts as parked only after 8 s without a visible reason to wait: red signal, barrier, a vehicle in front of
  it, or somebody crossing one of its ways who goes first. Crossing traffic is a reason for 30 s in total. The times are
  kept per car (`world.standing`) while any vehicle has it ahead, not per vehicle behind it, and start afresh when it moves or disappears.
* **Right turn against a player.** A player standing first at the opposite line is let go during the first 3 s of
  green, and until 6 s if he has begun to move.
* **Standing obstacle right before a junction.** With no room to get back before the stop line, the driver passes it
  straight into the junction. For that he needs the claim and the junction for himself (`Junction.claimAll`), with 5 s
  of green left. After 10 s without a chance he asks for it: nobody else gets a new claim there, and he goes when it is
  empty. The request must be repeated in every step, ends after 20 s, may come again 20 s later, and is not made if
  the way behind the junction is blocked; then he takes another way.
* **Too close.** To steer out a driver needs about 2.3 m. With less he rolls back first, and those behind him make room.
* **Giving up.** Whoever stands for 8 s during a pass gives it up and hands the junction back. If the car drives off
  while it is being passed, the driver lets it go and falls in behind.
* **Steering.** Yaw follows the way sideways, at most one radian per 4 m driven and 3 m/s2 to the side.
* **Lane change** only on roads with several lanes per direction: past something slower, then back to the left.
* **Way.** Random at every junction, weighted by road class and direction. Buses stay on bypass, arterials and main
  streets. Lots and dead ends are left out.

## Rain

`Traffic.setWetness(world, 0..1)`, linear in between; change it gradually. On a soaked road: speed 15 % lower (curves
too), braking 30 % weaker, time headway 40 % longer. These are chosen for the game, not measured.

## Hits

* Obstacle without `id` (wrecks): a hit as soon as the boxes overlap, wherever the centres are, or come within 0.1 m
  while approaching, from 1 m/s relative speed. Long steps are sampled every 2 m of relative motion.
* Obstacle with `id` (cars of players): their own screen reports hits, and it shows the traffic a little later than the
  server has it. So here only an overlap in at least 3 steps in a row and 0.3 s counts, as a fallback.

## No gridlock

1. Nobody enters a junction without room for the whole vehicle behind it. On a level crossing, moreover, nobody
   follows a vehicle that crawls just behind the tracks.
2. If everybody waits for somebody at an equal junction, whoever has lost patience goes.
3. Whoever has stood at the line for 25 s is let in, against the signs but never against a signal.
4. After 15 s at a junction where the way ahead is blocked, the driver picks another way.
5. A vehicle that has stood for 90 s and that nobody sees is replaced.

A player who parks in a junction or in an alley blocks it for as long as he stays and watches. That is intended.

## Signals and trains

Cycle 60 s, one green phase per signal group, amber 3 s, all red 2 s. The offset is the travel time along the main road.
Crossings: bell 25 s before the train, closed 5 s later, open 3 s after the last axle. One train per direction every
4 minutes, 22 m/s, 54 m long, on the single track in the middle of the corridor.

## What the player sees

![Station junction, bypass junction, crossing with train, vehicle kinds](traffic-signals.png)

Drawn by `tools/world/render_traffic.sh` from the same data as the game, without its materials and light.
NOT RUN IN STUDIO.

| Module | Side | Task |
|---|---|---|
| `world/traffic/SignalParts` | both | `generate(net) -> { primitives, heads, crossings }` and `STYLES`: 117 static parts for the server, records of all lamps and arms for the client |
| `world/traffic/Train` | pure | pose and pieces of the three cars |
| `client/traffic/SignalView` | client | lenses, crossing lamps, arms, train; `update(time, camera)` with the shared time |
| `world/traffic/VehicleShapes` | pure | box pieces of each vehicle kind: collision, tires, lamps places, fallback |
| `roblox/traffic_meshes/<kind>` | data | mesh bodies, generated by `tools/blender/traffic.py` |
| `roblox/TrafficBody` | both | model of a vehicle: `preload`, `new`, `frame`, `set`, `release`, `skin` |

Signal heads: one for each approach, beyond the junction on the left, 5.35 m above the road (free height 5.12 m), green
on the left, turned towards the stop line. Where the approach ends in a T, the pole stands opposite. Poles stand
0.55 m behind the paved edge. Crossing: post with crossed boards, two lamps in turn (1 Hz), an arm over the lane that
enters; the lane that leaves stays free. The lamps flash for 5 s before the crossing
counts as closed; then the arm comes down within 4 s.

The client keeps signals and crossings within 250 m of the camera in the world and the train within 700 m. The arms and
the train do not collide. Indicators flash with 1.4 Hz.

## Population

At most 24 vehicles in total and 12 per player. They appear 180 to 330 m from the players and vanish beyond 390 m, or
beyond 180 m if a race needs the road. "Out of sight" is a distance, not a line of sight: with a longer view on a
straight road the numbers have to grow. They are options of `Traffic.new`.

During a race vehicles leave the closed roads by the shortest way. Junctions the race passes through are shut for
everybody else; the others wait at the barrier or turn off before.

## Network

A snapshot has 10 bytes plus 13 per vehicle: 322 bytes for 24 vehicles, 3.2 kB per second at 10 Hz per client. It is
complete, so a lost one needs no repair. At most 72 vehicles fit below the limit of 1000 bytes for
[unreliable events](https://create.roblox.com/docs/reference/engine/classes/UnreliableRemoteEvent). The client shows the
state 0.2 s late. A player therefore sees a car up to 3 m behind its place on the server at 16 m/s. The Roblox side has
to decide which of the two counts for a collision.

## Known limits

* Vehicles are moved along lanes. They do not evade sideways or sound the horn, and roll back only a metre or two. Head to head with a
  player on the wrong side of the road, both stand until the player leaves.
* Right turns wait at the stop line, not in the middle of the junction.
* A player's way is extended in a straight line. One who comes round a bend is noticed late.
* Wheels stay on the pavement in the tests. The overhanging corners of the body were not checked against the kerb.
* Several player cars in a row: only a traffic vehicle in front of a car explains why it stands. Players queueing at green
  for more than 8 s can be taken as parked, and the vehicle behind then tries to pass them all.
* Whoever has once counted as parked does so until he moves: after missing a green for 8 s, he may be passed at once at the
  next one.
* At a junction without signals nobody knows which way a waiting player wants to go. A vehicle behind him may wait 30 s for
  no reason, and may pass him after that although he is still waiting for a gap.
* A player who starts later than 3 s after green can meet a vehicle turning right in front of him. It does not stop
  in the junction for him.
* No pedestrians: crosswalks only move the stop line.

## Vehicle bodies

One command builds all seven bodies from a few numbers per kind (Python with `bpy`, used here: Blender 5.3.1, `stylua` on PATH):

    python3 tools/blender/traffic.py

It writes `src/roblox/traffic_meshes/<kind>/` (ARCHITECTURE.md section 6) and stops with a message if a kind is over its
triangle, size or range limit. Two runs give the same bytes; `tests/world_traffic_meshes.spec.luau` decodes every mesh
and checks size, winding and that nothing is open towards a camera. Sizes and tire radii are repeated in the script, so
change them together with `VehicleKinds` and `VehicleShapes`.

The client shows boxes until a kind has loaded. The server builds boxes only; `TrafficBody.skin` lays the meshes over a
wreck on each client. NOT RUN IN STUDIO.
