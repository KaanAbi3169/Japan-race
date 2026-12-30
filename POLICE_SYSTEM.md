# Police system

State: **the rules (T-06-05, `src/world/emergency`) run in the district through `src/server/PoliceHost.luau`. Written and
tested in the CLI and the headless stand-in, waiting for review. NOT RUN IN STUDIO, not seen by any player.** Fire and
ambulance do not exist.

## Rule above all others

Units act on what they or a witness could know: last position, direction, speed, car, plate, time. The true position of the
player is not an input to any police decision.

How the code holds it:

* `Perception.Truth` is the only type of the true state, and `Perception.luau` the only module that takes it. No other
  module of the package requires `Perception`; a review checks `grep -rl Truth src/world/emergency` (Perception and a
  comment in EmergencyTypes).
* `Perception.observe` returns `Observations`: cars in view now, and calls that arrive now. `Dispatcher.step` takes those
  and the poses of its own units.
* Players have no identity for the dispatcher. A car in view is a `track`; after 1 s out of every view it gets a new number
  and has to be recognised by its plate, see Identity.
* Every goal with a case carries `evidence`: source, time and unit of what it rests on.
* Two answers of Perception go to the host, not to the dispatcher: `owner(track)` (whom to charge) and `hidden(place)` (may
  a unit appear here unseen). The second can only delay a unit that has its station already; after 10 s it tries another.

## Knowledge

| Source | Gives | Delay |
|---|---|---|
| Unit in sight | position, direction, speed, body, colour; plate within 40 m (night 25 m, less in rain and fog, never under 9 m) | none |
| Fixed speed camera | position, speed and plate, only of a car that is too fast in its direction | 2 s |
| Witness call | place of the caller, colour, rough type; reckless driving or a collision within 50 m only | 10 to 30 s |
| Lost sight | search area: every street he can have reached at 1.4 times the limits | grows |

* View: 60 degrees to each side, 20 m all around. Range 180 m by day, 120 m at night (60 m if his lamps are off), up to
  35 % less in rain and 60 % less in fog. Walls of the town and the terrain block it; vehicles, plants and bridge decks
  do not.
* Confidence is 1 (unit), 0.9 (camera) or 0.5 (witness) and halves every 20 s.
* For 4 s after losing sight units go on to where he should be, at most to the next junction. Then the search begins.

## Identity: one car, one case, one bill

* A car is the wanted one while it stays in view, and after that only by its plate.
* A car that merely looks like him (body, colour, a place he can have reached) puts the case **in doubt**: units follow
  it to read the plate. The same plate: the case goes on with everything he did. Another plate: let go at once and not
  followed again while it stays in view; the search for the wanted one goes on. Stopped without a plate read: released,
  no fine.
* What a car in doubt does under the eyes of a unit is its own offence and its own bill, whoever it is.
* A plate belongs to a case only if a unit read it while following the car. Photos and calls never add one to a case.
* Stopped or left alone in doubt, only the account of the car in view is closed; the search for the wanted one goes on.
* After a stop, a check or a broken off pursuit a car is left alone for 300 s, for dangerous driving and collisions for
  45 s only. Calls and photos about the drive before are ignored. Getting away or leaving before he was asked gives no pause.
* A plate that got away counts as known to flee for 240 s: its next offence starts at level 2.

## Phases and levels

Case: notice, stop request, pursuit, search, closed. Unit: patrol, respond, request_stop, pursue, search, post, block,
stand, return. **Every number that decides how strict the service is stands in `EmergencyConfig.luau`.** It is set for a
racing game: brisk driving is normal, being stopped is an event. Offences are measured from sightings:

| Offence | From | For |
|---|---|---|
| speeding | limit x 1.35 + 3 m/s | 1.5 s without a break |
| dangerous | limit x 2 + 5 m/s, or the wrong side | 3 s |
| red light, rail barrier | over the line faster than 9 m/s | red for 1.5 s |
| collision | 4 m/s his car brought into a car or person | |

Nothing during an organised event. For 6 s after it was struck nothing is held against a car, except a speed it drove before
the blow; another blow does not extend this, and only 6 s after it the next one can excuse anything. Whoever
hardly moved himself (under 4 m/s) is excused by every blow. **Whoever is pushed** (another car touches him and drives towards him at least as fast as he moves, and 2 s
after) is excused only from what the push causes:

* a collision he is pushed into, for officers and callers, if he was not more than 2 m/s faster than the push explains;
* a red light he is pushed over, under the same condition; being slow to stop, for 30 s in one case, then his time runs on;
* never speeding or dangerous driving. So two friends bumper to bumper win 30 s to stop, and the one in
  front may cross a red light as long as he is pushed: only the one behind answers for it.

Nobody is charged in place of the one who is pushed: that would let a car brake in front of another and make him pay.

| Level | Reason | Units | Pace, times the limit | Search ends after | Broken off after, in view |
|---|---|---|---|---|---|
| 1 | speeding, red light | 1, stop request | 1.5 | 60 s | 180 s |
| 2 | refusal: not stopped 12 s after the request (30 s if he slows down), or drove out of view | 2 | 1.9 | 90 s | 180 s |
| 3 | dangerous driving, collision | 3, the third waits at a junction ahead on its own lane | 2.4 | 120 s | 240 s |
| 4 | found again after getting away twice at level 3 | 4, roadblock with a gap, tire strip | 2.8 | 180 s | 300 s |

Every case ends: after 90 s in view without a unit near him, and after 360 s in any case. Nobody is asked to stop within
15 m of a level crossing or in a tunnel; he may roll on. Never above 50 m/s. There is no higher level. Weapons, injuries
and ramming do not exist: no goal ever leads to a car, only to a distance behind it. Prefecture, service, cars and signs
are fictional; no real force, badge or livery.

## Fairness

* Who is asked to stop is told why (speed, red light, collision, dangerous driving, or that his car looks like a wanted one).
* Nobody hears of a search, a find or a level before he himself was asked to stop. If it then turns out that he was only
  similar, he is told that he may go.

* The search ends by the last time a unit had him in view. Cameras and callers move its centre, never its end.
* A pursuit in view that nobody can end is broken off; then the pause under Identity begins. If the plate was read a fine
  comes by mail.
* Units exist from their station until they are back there. They come on duty at least 20 s by road from the last known
  place if a station allows it, never within 120 m of a player and not in open view within 450 m.
* A roadblock leaves at least 3.4 m of paved road without strip beside the unit. The strip lies only on his own side, never
  across an oncoming lane; with two lanes in his direction one of them stays open for everybody. Roads too narrow for that
  (streets, lanes, alleys) get none. It is planned to stand 6 s before he can arrive, on the way he was last seen on, after
  70 m of open road; if he turns out to be faster it is given up.
* With 3 or more bystanders within 30 m of a car faster than 18 m/s units drive 25 % slower, keep 50 m more distance, and
  posts and roadblocks are off until 10 s after. The level itself stays.

## How units drive

Decision: **units are moved along the lanes everywhere, also in view, and become physical when they are hit.** (Before the
host existed the plan was full vehicle physics near players.) Six more simulated chassis would cost more than
everything else on the server; this costs half a millisecond ten times a second.

* The core only gives goals (`EmergencyTypes.Goal`): place, heading, place on the road graph, gap to keep, wanted speed,
  speed on arrival, behaviour, lights. Any driver can follow them, so a real chassis can replace this one later.
* `LaneDriver` stays below a simulated catalogue car (4.2 m/s2, 7 m/s2 braking, 6 m/s2 sideways, 60 m/s;
  `tsurugane_yoiyami_rs`): no unit does what a player's car could not. It ignores the wet road and fuel.
* The host adds what the rules do not know (`regard`): stop lines without light and siren, closed level crossings always, and
  the vehicle ahead (traffic, wrecks, opponents, other units). With the lamps on it passes a standing queue
  after 3 s if the road is wide enough and nobody comes. `meets` is the last word: a unit never moves into anybody. It knows the true place of a car it is about to touch, and only stands still for it.
* **Race streets.** Edges closed for a race and the junctions it passes through (`TrafficHost.barriers`) are barriers for units
  too: no patrol, search, post, roadblock or station there, routes lead round them, and `LaneDriver` stops 4 m before the
  line if there is no other way. A unit inside when they close (the lobby, 8 s before the grid) goes as soon as nobody
  sees it, after 5 s in any case. A pursuit ends at the barrier; whoever hides in a closed street is searched outside.
* Turning round, with the lamps on the roof lit as a sign, begins only when no traffic comes within 7 s (after 20 s without a gap it drives on
  to the next junction instead), takes the 6 s the rules plan, but the car swings round in the width of the road: tighter than a real one.
* **Room.** Units react 0.6 s after what they see and keep a gap from which they can stop behind the best brakes of the
  catalogue (13 m/s2). No goal leads through a car the unit knows of, whatever its role: `Goal.ahead` names the next one on
  its way. The car a unit follows is never overtaken; a unit behind him never becomes a post or a roadblock.
* To a standing car in doubt whose plate it could not read the first unit drives up to 7 m from middle to middle.
* After a case beside it a unit stays 5 s. Past a standing car it goes after 4 s at 5 m/s with 2.9 m from middle to middle
  (`Goal.ahead.aside`), if the road is wide enough and free for 60 m; otherwise it takes another way after 12 s.
* `Goal.turn` = false: somebody is too near to turn round here. Any driver has to obey `ahead` and `turn`.

## What the host does

`PoliceHost` is called by `TrafficHost` right before each snapshot (10 per second), only in the world `district`.
`workspace` attribute `Police` = false switches it off. With `Traffic` = false (empty streets, for tests) there are no
units either unless `Police` = true.

* **Observes** every player with a car, also held and waiting ones. Opponents of the server are cars in the way, never
  observed and never charged. Whoever waits for his ground or is held by the server has a permit.
* **Contacts** (`Truth.contact`): with traffic and units from the crash report of the driver's device, which the server
  checks (`TrafficReport`), or from a lasting overlap on the server. Between players, and with opponents, from
  `network/TouchWatch`: shapes that are close and a leap of a velocity over 2.5 m/s within 0.1 s. Velocities are those
  before the leap, `toward` is the side that was hit. A wreck that is pushed again does not count.
* **Permit** in a race from the grid on, and after it until he is slower than 12 m/s, 12 s at most. The waiting list gives
  none.
* **Moves**: `GameServer.place` and `removeCar` announce every one before it happens.

| Moved by | Counts as |
|---|---|
| reset, station button, start of a race he entered, leaving a race on the grid, another or tuned car, exit | his wish |
| correction by the validator, no ground, ghost with somebody in it, parked on a grid, no start in time, fell out of the world | forced; for whoever had already fled, because he can bring it about: parked on a grid or no start in time is **his wish**, everything else is **recorded** (3 %), with a text that the game moved his car |
| repeated errors, profile replaced | forced |

  A lost connection cannot be told from leaving, so it is his wish: leaving must not be cheaper than stopping.

  The account is settled at that moment with `Cases.preview`, because the rules decide 0.6 s later and by then his profile may
  be closed. What was settled so is not charged again. When the server shuts down nobody is charged.
* **Money**: `GameServer.charge` -> `Consequences.of` with his cash -> `Profile.debit` ("police_fine"), which refuses what is
  not there. Then he is held for `wait` seconds where he stands, or towed to the first station.
* **Units on screen**: vehicle kind `police_car` in the snapshots of the traffic (ids 241 to 255), solid, with the text POLICE 警察 in a
  fictional livery without any crest. Driving into one at 4 m/s, measured straight against it, makes it a physical wreck
  and is a collision: one threshold for both (the device asks for 4.5). The unit is then out of service for 60 s. Slower, or
  scraping along it, it stays as solid as a wall and drives on. Placing a car removes no unit either: whoever is put onto
  one waits as a ghost until it has gone, 10 s at most, then he is moved to the station.
* **Secrets**: a player's snapshot has only units he sees (line of sight from above his car, now or in 0.7 s, kept 1 s) and those
  within 60 m, which he would hear. `Police` (remote) carries a text key, a reason and an amount, only to the driver it is about. Nothing comes back from clients.
* **Lamps**: two red lamps in turn, 1 Hz, all units in step with the shared clock: two flashes a second for the whole screen.
  Reduced motion: an even, darker glow. **No siren: the project has no sound yet.**
* Errors: five steps with an error in a row take the police off the road, the traffic goes on. Open cases end without a bill
  and whoever had been spoken to is told that he may go.

## Consequences

Plain data from `Consequences.of(outcome, level, cash)`; the server applies it. Never a car, a part or progress.

| Outcome | Fine, share of cash (cap in yen) | Wait | Car |
|---|---|---|---|
| complied | 1 % (5 000) | 4 s | stays |
| excused (moved by the server) | 1 % (5 000) | none | stays |
| escaped_known (got away after fleeing or from level 3, plate read; by mail) | 1.5 % (7 500) | none | stays |
| recorded (broken off, by mail) | 3 % (15 000) | none | stays |
| stopped after fleeing, level 1 to 4 | 2, 4, 7, 10 % (10 000 to 120 000) | 8 to 15 s | from level 3 towed to the garage as it is |
| abandoned (reset, garage, race or exit after being asked) | as stopped | none | stays |
| released, escaped | none | none | stays |

If the share comes to less than one yen the notice says that there is nothing to pay.

Whoever is known never gets off cheaper than by pulling over. Getting away before anybody read the plate is free.

## In multiplayer

One dispatcher per server, 6 units for all, 2 always on patrol. Higher levels first, but every case gets a first unit before
any gets a second. Other players are never witnesses.

## Measured

Simulated in the CLI, not in the game: units and suspects on lanes, no traffic, no crashes unless stated. 24 chases per line
from starts all over the district, beginning at that level with a unit 30 m behind, cut at 600 s
(`tests/world_emergency_rates.luau`). Share of outcomes and mean length:

| Driver | Level 1 | Level 2 | Level 3 | Level 4 |
|---|---|---|---|---|
| pulls over | stopped 100 %; 6 s | stopped 100 %; 5 s | stopped 100 %; 5 s | stopped 100 %; 5 s |
| 1.4 x limit, never stops | away 8 %, mail 92 %; 255 s | away 21 %, mail 79 %; 218 s | away 12 %, mail 88 %; 287 s | away 8 %, mail 92 %; 321 s |
| as fast as possible, straight on | away 100 %; 158 s | away 100 %; 166 s | away 100 %; 198 s | away 96 %, mail 4 %; 253 s |
| the same, spins once a minute | away 71 %, stopped 29 %; 122 s | away 54 %, stopped 46 %; 118 s | away 54 %, stopped 46 %; 128 s | away 42 %, stopped 58 %; 137 s |
| turns at most junctions | away 100 %; 181 s | away 100 %; 237 s | away 96 %, mail 4 %; 313 s | away 88 %, mail 12 %; 347 s |
| turns, then hides at the roadside | away 100 %; 174 s | away 100 %; 278 s | away 92 %, mail 8 %; 361 s | away 96 %, mail 4 %; 352 s |

away = out of view until the search or the longest time ended, nearly always with the plate read, so 1.5 % by mail. mail =
broken off in view, 3 %. Only 13 roadblocks stood in time in 120 chases at level 4 by drivers who do not pull over.

Requests to stop without any staging (four drivers per server, turning at random, 64 driver hours each): 1.0 per driver and
hour at the limit, all for red lights, 1.2 at 1.4 times the limit. At 1.8 to 2.2 times about 6.

Host, stand-in, build machine: 12 players, 6 units, a case at level 4, 24 cars of traffic, 150 s: 0.5 ms per step on
average, worst 6 to 7 ms, 3 of 1500 steps above 2 ms ("police many"). One step in six frames.

Cost: about 30 us per step (10 per second) with 12 players and 6 units, at most 0.3 to 0.6 ms, on the build machine. Building
the travel times takes about 70 ms once.

## Tests

`tests/world_emergency.spec.luau` (parts), `tests/world_emergency_law.spec.luau` (cases, identity, fines) and
`tests/world_emergency_pursuit.spec.luau` (whole pursuits) contain the five tests this document asked for:

1. A car behind a building for the whole search is not approached except by routine search paths.
2. Replacing the true position with a wrong one does not change any decision while the car is out of sight.
3. Every spawn position is out of view.
4. For each level an escape exists on the district graph, found by search (8 starts per level).
5. A stationary, compliant player is never rammed.

What the police must not do to players (`tests/headless/PoliceFair.luau`): "police shoved", "pushed on", "lookalike",
"scrape", "errors", "race streets", "driving", "notice", "copy", "beside", "evasion", "shutdown".

The host: `tests/world_emergency_host.spec.luau`, `tests/network_touch.spec.luau`, and in the stand-in (`tests/headless/Police.luau`,
`PoliceHostAlone.luau`) the scenarios "police stop", "reset", "race", "off", "escape", "two players", "contacts", "many",
with 53 planted errors in `tests/headless/mutations.py` (95 to 147).

`tests/world_emergency_mutations.py` plants 58 defects in a copy and expects the specs to fail; run it by hand.

## Open: balance

Measure with real driving before anything is tuned: flat out nearly everybody gets away, at 1.4 x the limit without ever
stopping hardly anybody does (table above). Driving faster must not be the better way out of a case.

A race is one too: units stop at its barriers, so whoever is chased and drives into the closed streets, or has a friend start a
race there, loses them, and the search outside ends by its time. Decide after real play whether that is wanted.

## Not done

* Anything in Studio: feel of the crash into a unit, readability of the notice, smoothness at a real delay.
* Siren (no sound in the project). A map of the searched streets (`Dispatcher.searchArea` is ready).
* Tire strip as damage: roadblocks are units standing across, the strip is neither visible nor felt.
* Traffic yielding to units. They queue and pass standing ones only, so in dense streets they are slower than in the table
  above; those figures are without traffic.
* A friend who pushes another car into a unit takes the unit off the road for 60 s and nobody pays (see Phases and levels).
* A unit still inside a closed street vanishes after 5 s, also in view.
* A drive around a unit that stands across the road is up to the player; no unit is a physical body before it is hit.
* Wet road, fuel and damage of units.
* Collision of two player cars is recognised on the server from delayed poses; thresholds need real network conditions.
* The lamp switch of a car comes from the client: with lamps off at night he is seen from 60 m instead of 120 m, for everybody.
* All cars of one model look alike to a witness, there is no paint yet: doubt is more frequent than planned.
* Places beside the road graph (car parks, yards): units come as near as the road goes.
* Fire and ambulance dispatch.
* Ideas for more ways out: multi-storey car parks and tunnels as places without view, waiting among parked cars of the same
  colour, a paint shop as an unseen change, a train at the level crossing as a barrier.

## Texts

`src/shared/localization/Police.luau`, English, German, Japanese: calm and factual. The client adds the amount.
