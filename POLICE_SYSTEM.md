# Police system

State: **planned**, task T-06-05. No code exists.

## Rule above all others

Units act on what they or a witness could know: last position, direction, speed, car, plate, time. The true position of the
player is not an input to any police decision. Code review rejects a direct read of it outside the perception module.

## Knowledge

| Source | Gives | Delay |
|---|---|---|
| Unit in sight | position, direction, car, driver behaviour | none |
| Fixed speed camera | position and plate at that moment | 2 s |
| Witness call | place, colour, rough type | 10 to 30 s |
| Lost sight | search area that grows with time and road speed | grows |

Confidence falls with age. Changing plate or car only helps when nobody saw the change.

## States

Patrol, notice, stop request, pursuit, search, close. A unit needs a reason to leave patrol: measured speed, dangerous
driving, collision or a matching report.

| Level | Reason | Response |
|---|---|---|
| 1 | speeding, red light | one unit, stop request |
| 2 | refusal to stop | two units, radio description |
| 3 | dangerous driving, collision | coordinated units, closed junctions |
| 4 | repeated flight | roadblocks with a gap, tire deflation device |

There is no higher level with military vehicles. Lethal force does not exist in the game.

## Fairness

* Police cars use the same physics, damage and fuel as player cars.
* Units arrive along roads from a station or patrol route and never appear in view.
* A roadblock always leaves a drivable or walkable way and is set up at least 6 s before arrival.
* Without sight for 60 to 180 s, depending on level, the search ends.
* Traffic yields; units lower the level when bystanders are at risk.

## Consequences

Stopping early costs a small fine. Arrest costs a fine, towing and time, never a car or saved progress. All amounts are
decided on the server and limited to a share of cash, so a beginner can continue.

## In multiplayer

One dispatcher per server with a shared unit limit. A pursuit concerns the drivers involved; others can only be witnesses.

## Tests before acceptance

1. A car behind a building for the whole search is not approached except by routine search paths.
2. Replacing the true position with a wrong one does not change any decision while the car is out of sight.
3. Every spawn position is out of view.
4. For each level an escape exists on the district graph, found by search.
5. A stationary, compliant player is never rammed.
