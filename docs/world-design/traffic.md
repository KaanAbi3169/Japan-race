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
  barrier, then `Link.rank`, then left before right at equal junctions, then who has waited longer. A vehicle that
  has to give way enters only if it is through 1.5 s before the other one arrives.
* **Players at junctions.** Somebody who has to give way waits for every player who is on the way there. Somebody with
  priority goes, unless the player can no longer stop with 5 m/s2.
* **Standing obstacles.** After 3 s behind a parked car the driver looks for a way round: in its lane, or over the
  opposite lane if that is free for the whole time. The stretch is booked, so oncoming traffic waits.
  On the bypass it changes lanes. In an alley there is no room, and it waits.
* **Lane change** only on roads with several lanes per direction: past something slower, then back to the left.
* **Way.** Random at every junction, weighted by road class and direction. Buses stay on bypass, arterials and main
  streets. Lots and dead ends are left out.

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
4 minutes, 22 m/s, 54 m long, 1.9 m left of the axis of the corridor.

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

* Vehicles are moved along lanes. They do not evade sideways, sound the horn or drive backwards. Head to head with a
  player on the wrong side of the road, both stand until the player leaves.
* Right turns wait at the stop line, not in the middle of the junction.
* A player's way is extended in a straight line. One who comes round a bend is noticed late.
* Wheels stay on the pavement in the tests. The overhanging corners of the body were not checked against the kerb.
* No pedestrians: crosswalks only move the stop line.
