# Racing opponents

State: the pure core and the adapter of the server exist. The core is tested offline, the adapter in the headless
stand-in. NOT RUN IN STUDIO. All times and contacts below are `simulated`.

Code: `src/world/racing_ai`. Pure, deterministic, SI units.

| Module | Task |
|---|---|
| `Ribbon` | the road of a course as stations every 2 m: middle, both edges, crossfall, curvature |
| `RacingLine` | ideal line between the edges, curvature, gradient and crests along it |
| `Pace` | figures of a car from its data sheet, speed profile along a line |
| `Skill` | what a skill of 0 to 1 means, down to -0.6 for a learner |
| `Sight` | what he has seen of the cars around, one reaction time old |
| `Racecraft` | what to do about them: follow, pass, go round, make way, leave room |
| `Driver` | the driver: reads pose and neighbours, writes `Types.Controls` |
| `Courses` | ribbon and line of an event, built once per server |

## Use

```lua
local prepared = Courses.prepare(world, event.id, event.course.circuit, event.course.gates) -- once per event
local driver = Driver.new({
	ribbon = prepared.ribbon, line = prepared.line, spec = spec, figures = Pace.figures(spec, measured),
	skill = 0.5, seed = seed, greenAt = greenAt, laps = event.laps,
})
-- before every vehicle step
Driver.update(driver, now, dt, sim.body, cars, ownCar, controls)
Driver.inspect(driver, sim.condition) -- after damage; cheap, may run every step
Driver.setWater(driver, weather.waterDepth) -- mm, when the weather changes
if missed then -- `missed` of the entrant in src/race/Race.luau
	Driver.goBack(driver, course.gates[entrant.gate].center)
end
if driver.wantsReset then
	local position, heading = Driver.resetPlace(driver, cars)
	if position then -- nil: no free place now, ask again
		-- move the car, then
		Driver.reset(driver)
	end
end
```

* `cars` holds one record per car on the course, players included: `id`, `position`, `velocity`, `back`, half width and
  half length. The own record is in the list; the host refreshes it. `id` stays the same for the whole race; without it
  the record itself stands for the car, so the host must not build new records every step.
* A step with `dt` of 0 or less, or a pose that is not finite, is skipped: controls and state stay as they were. Another
  car with such a pose is not seen.
* `driver.finished` is true from the finish line on, `state == "retired"` when he gives up. Both slow down at the side and
  never ask for a reset. The host may remove them; a few seconds after the finish they are off the racing line.
* `Driver.lights(driver)` returns brake, hazard warning and indicator (-1 left, 0, 1 right).
* `Driver.setFigures` replaces the figures during the race, `Driver.setGrip` is for losses of grip other than water.
* `measured` is what `Catalog.performance` returns, or the server's own figures of a tuned car.

## In the game

| Module | Task |
|---|---|
| `src/race/Lineup` | which cars, skills and names fill a grid (pure) |
| `src/race/Director`, `Race`, `Rewards` | opponents as entrants ("guests"), places, prizes (pure) |
| `src/server/Opponents` | the cars: builds, drives, damages, resets and removes them |
| `src/client/NameTag` | the name above the car; the car itself is drawn like that of a player |

* **When**: in every race of the district the grid is filled up to 6 cars, players included. On the proving ground only if
  asked for. `Opponents` on the workspace sets another number, 0 = none. At most 10 on a server; fewer when they would take
  more than 2 ms of a frame, by their own measurement.
* **Who**: each opponent drives for the class of one entrant, in one of the two catalogue cars closest to that class. The
  skill is corrected by the difference of the reference times. Names are localisation keys (`shared/localization/Drivers`).
* **How good**: the middle of the field has skill -0.4 + 1.25 * wins / (races + 4) over all cars of the player, mean over the
  players; the field spreads 0.15 to both sides. Without races he meets skills of about -0.55 to -0.25: alone in
  the starter car, -0.6, -0.4 and -0.2 take 45, 25 and 13 % more than the reference time of the town circuit. Nothing
  changes during a race.
* **Grid**: a beginner starts in front of all of them, from skill 0.5 on behind all of them.
* **Prize**: place and field count the players and the opponents of the own class. That amount times 0.55 + 0.45 * level
  (0 to 1, mean of the opponents who drove at least half the distance), but never less than the same race would have paid
  without opponents. A won race against them counts in the record of the car.
* **End**: with the last player in the race, not with the last opponent. A fast opponent does not start the 30 s of grace.
  Cars go 6 s after the finish or the end, 3 s after giving up, at once when the next grid forms.
* **A player who does not start**: without a touch of the accelerator for 8 s after green (12 s after he was put on the grid)
  his car goes to the first station and he waits 60 s for the next race. Waiting for ground does not count (at most 10 s).
  Being pushed is no sign of life. Everybody still behind the start line then has his whole time again: 15 s. Of those who
  try and do not get over the line only the foremost goes at a time, without a pause the first time and with it when it
  happens again without a race he drove in between.
* **Who presses Leave before the start line** is taken off the grid as well, and the others have their whole time again.
  After green and without a touch of the accelerator he pauses like an idle one.
* **Taken out by the game**: opponents who ran out of time or whose car failed on the server still count in the field and in
  the prize. Those who wrecked their car count only from half the distance on. All of them pull over and are gone after 3 s.
* **Physics**: owned by the server, `PreSimulation` and `PostSimulation`, the same `ChassisAdapter` and `CarDamage` as for a
  player. A player's device can claim damage only for its own car, as before; what it does to an opponent the server's
  own collision decides.
* **The car of a player counts 0.3 m wider and 0.6 m longer** at each side: his device and the server see each other's
  cars a moment late. Without it a player who drives straight on was hit in the stand-in.

## Fairness

* The only output is the control record a player fills. Body, forces, grip and engine are never touched, and no function
  takes the place in the race or the distance to a player. So there is no rubber banding to switch off.
* He uses the same assists as a player. Pedals move as fast as with a player's keys; the wheel at 5 per second, the rate
  at which a player's keys return it (3 when turning in; a stick or wheel has no limit).
* He knows: the road, the water on it, the state and the data sheet of his car, and the other cars as they were one
  reaction time ago. He looks as far ahead as he needs to stop: 40 m plus the way of his reaction time and 1 s plus
  the braking distance with 15 %, 250 m behind. Bends do not hide a car: whoever stands on the course is announced to a
  field in reality too. He does not know what another car is about to do, only its speed and whether it brakes.
* Skill changes the numbers below and nothing else.

| Skill | 0 | 1 | Meaning |
|---|---|---|---|
| `grip` | 0.50 | 0.88 | share of the sideways grip he plans with |
| `brake` | 0.40 | 0.82 | share of the braking he plans with, so the braking point |
| `line` | 0.40 | 1 | from the middle of the road to the ideal line |
| `wander` | 0.35 m | 0.05 m | slow drift around the line |
| `throttle` | 0.88 | 1 | pedal on straights |
| `launch` | 0.6 s | 0.28 s | from green to the pedal, times 0.8 to 1.3, at least 0.2 s |
| `form` | 3.4 % | 3 % | standard deviation of grip and braking from race to race, at most 0.9 of the grip |
| `feel` | 1.5 % | 0.8 % | the same of the speed from corner to corner |
| `reaction` | 0.45 s | 0.2 s | until he acts on others |
| `mistakes` | 0.14 | 0.012 | chance per corner |
| `room` | 1 m | 0.8 m | wanted beside another car |

Values between are linear. A mistake is braking late, running wide or losing his nerve in a corner, drawn from
`src/core/Rng` with the driver's seed. Equal seed and equal inputs give the same race.

## Line

1. The route of the event becomes a ribbon. The whole width between the kerbs counts, except on the bypass, where a
   median separates the directions: there only the own side.
2. The limits are the edges less half a car (1 m) and 0.5 m of room.
3. The line is the offset with the least sum of squared curvature between the limits, relaxed from coarse to fine.
4. Speed: at each station the friction circle allows a speed for curvature, crossfall and crest. A backward pass limits
   it by braking, a forward pass by the engine. A second profile, for a line parallel to the road, applies as far as he
   has left his line.

Ribbon and line take 10 to 25 ms each per event, the profiles of a driver up to 1 ms each.

## Control

* **Steering**: curvature of the line plus correction of the place and direction he will have 0.3 s later, when the tires
  have answered. What stays over in a long bend he learns, but not while he changes his place. Opposite lock above 5
  degrees of slip.
* **Pedals**: the gradient of the profile as feed forward plus the difference in speed. On grass at most 30 % brake, so
  that the wheels still steer.
* **Changing place**: at most 3 m/s2 sideways, less in a bend, and never faster than he can stop at the new place.
* **Following**: the speed from which he stops behind a car that brakes as hard as he does (Gipps 1981).
* **Passing**: only when the road beside his line allows more speed than the car ahead drives and the place is free. He
  sticks to a side for 2.5 s, does not move back towards the slower car while beside it, and gives up for 5 s after 4 s
  without gaining. With little room beside him he goes past at most 12 m/s faster.
* **A car that stands** (or crawls below 3.5 m/s): he stops 6 m behind it, steers round by hand at 3.5 m/s, and reverses first
  when he is too close to turn. In the first 1.5 s after the start he waits instead, because the grid is about to go.
* **Two standing cars** on opposite sides: the nearer one decides. The one behind it closes its side only when the way
  between them is too short to change sides, otherwise he drives a slalom.
* **Little room** beside a standing car limits him by the place where his line will be, from the moment he sees it.
* **An oncoming car** counts as in his way wherever it is: he brakes for his share of the gap, moves to the freer side
  and keeps 8 m/s until he is there.
* **Room**: whoever is beside keeps his lane through the bend, both leave `room` or what the road has. When it gets too
  narrow, the car whose overlap is lost lifts. With somebody close behind he does not weave.
* **Trouble**: standing or facing the wrong way he reverses and turns. He first lets everybody pass who will be there
  within 5 s (9 s if he has to turn round), for 15 s at most. `wantsReset` after 9 s without progress, 14 s while turning
  round, 20 s in a jam, 4 s more than 4 m off the road, or after `goBack`.
* **Reset place**: where he was last on the road or up to 120 m further back, on his line or at either side, at least
  4 m from other cars and not within 5 s of one that is coming.
* **Losing confidence**: whenever he runs wide in a bend he plans with 3 % less grip from then on, down to 0.75 of his
  usual share. Three town races of ten laps with six cars: 18 s off the road in total instead of 88 s.
* **Water**: the tire model of the simulation says what grip is left at every speed, less 8 %; he plans with at most 0.8
  of it and stays below the speed at which 12 % are lost to floating.
* **Damage**: braking points follow the state of the brakes, corner speed the flattest tire, the wheel the steering. Below
  0.3 of the electronics he brakes without ABS, earlier and softer. He retires without a wheel, below 0.25 of the
  brakes, 0.35 of the steering or 0.1 of the engine, and after three resets within 90 s.
* **After the finish** he slows down evenly at 3.5 m/s2 or less if the road is long enough, over 200 m at least, moves to
  the left below 20 m/s and stops behind whoever stands there. The ribbon of a sprint ends 245 m behind the line.

* **Out of the race** (`Driver.giveUp`, also called when the referee takes him out): he slows down and pulls over.

## Measured

`tools/world/racing_ai_matrix.luau`: full vehicle simulation at a host step of 60 Hz (body 240 Hz, tires 960 Hz), exact road
surface, `src/race/Race.luau` as referee. Beside the pavement there is grass; kerbs and walls are missing. Contacts are
a simple impulse between boxes, so their number says more than their consequences.

### Alone

`solo all all 0,0.5,1 1`: 126 runs, all finished, no wheel beside the road, no recovery, no reset. Seconds, and the
difference to the reference time of the rating in `src/race/Events.luau`:

| Event | Car | Reference | Skill 0 | Skill 0.5 | Skill 1 |
|---|---|---|---|---|---|
| town_circuit | kobune_hiyori_1600 | 111 | 118.6 (+6.9 %) | 109.2 (-1.6 %) | 103.0 (-7.2 %) |
| town_circuit | kobune_tomari | 100 | 110.7 (+10.7 %) | 101.2 (+1.2 %) | 95.7 (-4.3 %) |
| town_circuit | tsurugane_yoiyami_rs | 82 | 96.3 (+17.5 %) | 85.7 (+4.5 %) | 80.4 (-1.9 %) |
| town_circuit | ridgemark_saltpan_70 | 82 | 95.0 (+15.8 %) | 83.1 (+1.4 %) | 77.9 (-5.0 %) |
| town_circuit | kaltenrode_markgraf_v8 | 74 | 94.9 (+28.2 %) | 80.4 (+8.7 %) | 73.0 (-1.3 %) |
| town_circuit | veltrani_falcetta | 67 | 85.4 (+27.4 %) | 72.5 (+8.1 %) | 67.2 (+0.2 %) |
| town_circuit | shiranami_isoshigi | 67 | 83.3 (+24.3 %) | 72.6 (+8.3 %) | 67.8 (+1.1 %) |
| pass_run | kobune_hiyori_1600 | 340 | 386.5 (+13.7 %) | 329.9 (-3.0 %) | 292.4 (-14.0 %) |
| pass_run | kobune_tomari | 315 | 362.3 (+15.0 %) | 310.2 (-1.5 %) | 271.6 (-13.8 %) |
| pass_run | tsurugane_yoiyami_rs | 271 | 330.4 (+21.9 %) | 278.5 (+2.8 %) | 243.8 (-10.0 %) |
| pass_run | ridgemark_saltpan_70 | 271 | 329.6 (+21.6 %) | 276.7 (+2.1 %) | 242.4 (-10.6 %) |
| pass_run | kaltenrode_markgraf_v8 | 252 | 336.3 (+33.5 %) | 275.4 (+9.3 %) | 236.8 (-6.1 %) |
| pass_run | veltrani_falcetta | 234 | 302.5 (+29.3 %) | 248.5 (+6.2 %) | 216.0 (-7.7 %) |
| pass_run | shiranami_isoshigi | 234 | 289.9 (+23.9 %) | 241.1 (+3.0 %) | 209.2 (-10.6 %) |
| ring_circuit | kobune_hiyori_1600 | 147 | 155.4 (+5.7 %) | 142.9 (-2.8 %) | 133.6 (-9.1 %) |
| ring_circuit | kobune_tomari | 133 | 144.8 (+8.9 %) | 133.4 (+0.3 %) | 123.4 (-7.2 %) |
| ring_circuit | tsurugane_yoiyami_rs | 110 | 124.5 (+13.2 %) | 111.0 (+0.9 %) | 103.5 (-5.9 %) |
| ring_circuit | ridgemark_saltpan_70 | 110 | 123.0 (+11.8 %) | 106.9 (-2.8 %) | 100.0 (-9.1 %) |
| ring_circuit | kaltenrode_markgraf_v8 | 100 | 122.2 (+22.2 %) | 104.2 (+4.2 %) | 94.9 (-5.1 %) |
| ring_circuit | veltrani_falcetta | 91 | 110.9 (+21.8 %) | 94.1 (+3.4 %) | 87.2 (-4.2 %) |
| ring_circuit | shiranami_isoshigi | 91 | 109.9 (+20.8 %) | 97.1 (+6.7 %) | 90.7 (-0.3 %) |
| river_sprint | kobune_hiyori_1600 | 114 | 127.8 (+12.1 %) | 114.6 (+0.5 %) | 105.7 (-7.2 %) |
| river_sprint | kobune_tomari | 106 | 119.8 (+13.0 %) | 106.3 (+0.3 %) | 98.2 (-7.4 %) |
| river_sprint | tsurugane_yoiyami_rs | 91 | 109.0 (+19.7 %) | 92.4 (+1.5 %) | 83.5 (-8.3 %) |
| river_sprint | ridgemark_saltpan_70 | 91 | 108.4 (+19.1 %) | 91.7 (+0.7 %) | 82.8 (-9.0 %) |
| river_sprint | kaltenrode_markgraf_v8 | 84 | 108.8 (+29.5 %) | 91.4 (+8.9 %) | 80.5 (-4.2 %) |
| river_sprint | veltrani_falcetta | 78 | 99.1 (+27.1 %) | 83.2 (+6.7 %) | 73.6 (-5.7 %) |
| river_sprint | shiranami_isoshigi | 78 | 95.8 (+22.8 %) | 81.3 (+4.2 %) | 73.7 (-5.5 %) |
| oval_lap | kobune_hiyori_1600 | 100 | 103.9 (+3.9 %) | 100.6 (+0.6 %) | 97.7 (-2.3 %) |
| oval_lap | kobune_tomari | 91 | 95.3 (+4.8 %) | 92.2 (+1.3 %) | 89.4 (-1.7 %) |
| oval_lap | tsurugane_yoiyami_rs | 67 | 75.2 (+12.3 %) | 70.8 (+5.8 %) | 68.0 (+1.5 %) |
| oval_lap | ridgemark_saltpan_70 | 67 | 74.1 (+10.6 %) | 67.2 (+0.3 %) | 64.6 (-3.5 %) |
| oval_lap | kaltenrode_markgraf_v8 | 59 | 72.8 (+23.3 %) | 65.8 (+11.6 %) | 60.2 (+2.0 %) |
| oval_lap | veltrani_falcetta | 56 | 67.5 (+20.5 %) | 61.7 (+10.1 %) | 58.1 (+3.7 %) |
| oval_lap | shiranami_isoshigi | 56 | 71.2 (+27.1 %) | 69.3 (+23.8 %) | 67.6 (+20.7 %) |
| quarter_mile | kobune_hiyori_1600 | 19 | 20.9 (+6.7 %) | 20.1 (+2.8 %) | 19.4 (-0.8 %) |
| quarter_mile | kobune_tomari | 18 | 19.5 (+7.5 %) | 18.7 (+3.3 %) | 18.0 (-0.3 %) |
| quarter_mile | tsurugane_yoiyami_rs | 14 | 15.8 (+7.5 %) | 15.2 (+3.2 %) | 14.6 (-0.5 %) |
| quarter_mile | ridgemark_saltpan_70 | 14 | 14.7 (-0.4 %) | 14.2 (-3.2 %) | 13.9 (-5.7 %) |
| quarter_mile | kaltenrode_markgraf_v8 | 12 | 13.3 (+3.4 %) | 12.8 (-1.2 %) | 12.2 (-5.1 %) |
| quarter_mile | veltrani_falcetta | 11 | 12.5 (+5.7 %) | 12.0 (+2.0 %) | 11.7 (-1.3 %) |
| quarter_mile | shiranami_isoshigi | 11 | 13.0 (+10.1 %) | 12.5 (+6.2 %) | 12.1 (+2.8 %) |

At skill 0.5 every car is within 10 % of its reference except the Isoshigi on the oval: 56 s asks for an average of 68 m/s,
more than its top speed of 65.5 m/s. That reference cannot be reached by anybody in this car.

Spread over 20 seeds, `tsurugane_yoiyami_rs` alone:

| Event | Skill | Best s | Mean s | Worst s | Standard deviation | Mistakes per run |
|---|---|---|---|---|---|---|
| town_circuit | 0 | 92.96 | 94.63 | 97.39 | 1.08 % | 1.25 |
| town_circuit | 0.5 | 84.37 | 85.08 | 85.94 | 0.44 % | 0.40 |
| town_circuit | 1 | 79.68 | 80.01 | 80.60 | 0.30 % | 0.05 |
| river_sprint | 0 | 104.89 | 107.57 | 110.38 | 1.18 % | 2.35 |
| river_sprint | 0.5 | 89.29 | 91.15 | 92.90 | 0.86 % | 1.15 |
| river_sprint | 1 | 82.15 | 82.66 | 83.98 | 0.60 % | 0.20 |

Water, the same car at skill 0.5, seconds. 180 runs (3 cars, skills 0, 0.5 and 1, dry to 1.2 mm),
179 without a wheel beside the road, all finished; one ran 0.6 m wide on the river sprint (0.5 mm, V8, skill 1).

| Event | dry | 0.3 mm | 0.5 mm | 0.8 mm | 1.2 mm |
|---|---|---|---|---|---|
| town_circuit | 85.7 | 91.0 | 96.8 | 98.0 | 99.8 |
| oval_lap | 70.8 | 73.2 | 76.2 | 100.0 | 118.4 |
| river_sprint | 92.4 | 99.8 | 106.7 | 109.3 | 114.8 |
| pass_run | 278.5 | 304.0 | 327.8 | 327.6 | 328.7 |

### Fields

`summary all 5`: per event five seeds with six different cars at skill 0.5, slowest in front, and five with six equal
cars, skills 0.3 to 0.8, slowest in front (four cars on the quarter mile). All 340 cars finished. Mean per race:

| Event | Field | Overtakes | Contacts | Harder than 2 m/s | Hardest m/s | Off road, all cars s | Resets, total |
|---|---|---|---|---|---|---|---|
| town_circuit | mixed | 11.0 | 2.0 | 1.8 | 8.2 | 0.9 | 0 |
| town_circuit | equal | 2.0 | 1.2 | 0.8 | 7.2 | 0.0 | 0 |
| pass_run | mixed | 8.6 | 1.0 | 0.6 | 4.3 | 1.1 | 0 |
| pass_run | equal | 2.2 | 0.8 | 0.4 | 5.4 | 3.7 | 1 |
| ring_circuit | mixed | 11.4 | 2.0 | 1.6 | 9.3 | 0.3 | 0 |
| ring_circuit | equal | 2.8 | 1.0 | 0.6 | 4.8 | 1.1 | 1 |
| river_sprint | mixed | 7.0 | 1.6 | 1.6 | 7.3 | 1.7 | 1 |
| river_sprint | equal | 0.2 | 0.8 | 0.2 | 3.0 | 3.8 | 1 |
| oval_lap | mixed | 10.0 | 0.8 | 0.2 | 3.9 | 1.7 | 1 |
| oval_lap | equal | 2.4 | 0.4 | 0.0 | 1.3 | 0.4 | 0 |
| quarter_mile | mixed | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 | 0 |
| quarter_mile | equal | 0.0 | 0.0 | 0.0 | 0.0 | 0.0 | 0 |

* Contacts happen: about 0.9 harder than 2 m/s per race of six on the roads. No rule seeks contact.
* 25 further races of the mixed field on the ring gave 2.2 of them per race, 1.4 before the last change of the rules for
  standing cars; none was harder than 10 m/s.
  In the game a field holds two models of about the same speed.
* Five resets in 60 races. Without walls a car that runs wide can pass beside a gate and is put
  back before it.
* Equal cars hardly overtake: 0.1 of skill is worth 1 to 2 s over the whole town race, too little on a 7 m road.
  On a narrow road the driver in front therefore decides much of the result.

### Somebody who does not play along

A car on rails that takes no notice of anybody (`script` of an entry in the matrix tool), against one or five opponents.
Before is the first version of this package, after the present one, same scripts:

| Case | Before | After |
|---|---|---|
| parked on the line, 80 places, up to 290 km/h | 43 hits over 2 m/s, hardest 69.7; 40 never got past | no hit, all past |
| crawls at 3, 8 or 15 m/s, 81 runs | 28 hits over 2 m/s, hardest 54.5 | 1 hit, 6.0 m/s |
| comes towards him at 15 or 30 m/s in the middle, 36 runs | 24 hits, hardest 89.8 m/s | 3 hits, hardest 37.9 m/s |
| stays on the grid for ever, one car in front of 5 opponents, four events | - | all 20 away within 16 s, 2 resets |
| the same, two cars in front of 4 | - | town, river, ring: all 12 away within 32 s, 8 resets; pass: nobody in 60 s |
| beside him, keeps the edge or moves in, 36 runs | 30 hits over 2 m/s, hardest 7.6 | 6 hits, hardest 2.3 |
| brakes with 9 m/s2 6 to 25 m ahead, 81 runs | 18 hits over 2 m/s, hardest 12.2 | 9 hits, hardest 9.9 |
| two parked cars on opposite sides, 8 to 15 m apart, 45 runs | 16 never got past | no hit, all past |
| parked beside the line in a bend, 414 runs | 19 contacts over 2 m/s, hardest 27.0 | 11, hardest 5.4 |

The two rows of the grid were measured anew on the real grid places after a review: an earlier "30 of 30, no reset" did not
hold there. Two standing cars close the 7 m of the pass, so the game takes idle cars away (see "In the game").

"Before" of the last two rows is the version before they were looked at.

The rest: at 30 m/s against 34 m/s of his own a bend leaves too little time, and a car that stops 6 m ahead of him cannot
be missed with a human reaction time.

### Cost

`cost town_circuit`, 4 shared cores, other work running at the same time, so rather too high than too low:

| | Driver us per step | Vehicle us per step | CPU per car and second |
|---|---|---|---|
| native, host 60 Hz, 6 cars | 3.8 | 42 | 2.8 ms |
| native, host 240 Hz, 6 cars | 2.0 | 15 | 4.0 ms |
| interpreted, host 60 Hz, 6 cars | 9.8 | 218 | 13.7 ms |
| interpreted, host 240 Hz, 6 cars | 7.1 | 75 | 19.8 ms |

The interpreted rows are from the first version of this package; the vehicle is the same.

## Where to run them

Recommendation: **on the server, full physics, host step 60 Hz, the same car code as players. No reduced tier.**

* Five opponents cost about 0.3 ms of CPU per 60 Hz frame here in native code, of a frame of 16.7 ms. Ray casts, forces and
  replication of the engine come on top and are unknown until Studio. A host step of 240 Hz costs a third to twice as much and
  changes nothing inside, because the body already runs at 240 Hz and the tires at 960 Hz.
* The server decides results already. Roblox documents that it cannot verify physics of parts a client owns
  ([network ownership](https://create.roblox.com/docs/physics/network-ownership.md)); a client that owns opponents could stop
  them. `SetNetworkOwner(nil)` keeps them on the server.
* Native code is documented for server scripts and for clients on Android only
  ([native code](https://create.roblox.com/docs/luau/native-code-gen.md)). Interpreted, the same car costs about 4 times as
  much, which a phone would pay as well as rendering.
* If the profiler asks for it: one `Actor` per race, `task.desynchronize` for driver and vehicle core, forces applied in
  the serial phase ([parallel Luau](https://create.roblox.com/docs/scripting/multithreading.md)). An actor per car would have to
  share the poses.
* The price: the same page on ownership warns of jitter when a client's car touches a part the server owns. The traffic had
  the same problem and solves it on the driver's client (ARCHITECTURE.md, Traffic). Test this first in Studio.
* `Workspace.AuthorityMode = Server` would remove that seam, but it needs the whole vehicle in
  `RunService:BindToSimulation`, and a client replays predicted frames after a misprediction
  ([server authority](https://create.roblox.com/docs/projects/server-authority.md)). Not a decision for the opponents alone.

## Rivals with a weakness to learn (proposal)

Not built. `Opponents` draws the skill at random around the level of the player. Each one is a skill record with one number moved, constant from race to race, so that a player can find it:

| Rival | Changed | What the player learns |
|---|---|---|
| Early braker | `brake` as at skill 0.2, `grip` as at 0.8 | outbrake into the hairpin, not on the exit |
| Straight-line hero | `throttle` 1, `launch` 0.28, `grip` as at 0.3 | stay close on the straight, pass in the bends |
| Middle of the road | `line` 0.4, rest 0.8 | the outside line carries more speed out |
| Nervous | `mistakes` 0.3, rest 0.8 | pressure is not needed, patience is: he errs by himself |
| Slow starter | `launch` 1.2, rest 0.85 | win the first corner |

`Driver.new` takes a level only; it would have to accept a `Skill` record.

## Limits

* `CarModel` has no indicators, so of `Driver.lights` only the brake lamps are shown; low beams follow the weather.
* The streets of an event are closed; whatever is still on them he sees like any other car.
* While the terrain of a new server is still being built, a car that leaves the road falls out of the world and is out.
* Without brakes or a wheel he can only roll to a stop, off the road if a bend comes first: remove retired cars soon.
* A car that spins right in front of others is hit. He waits for those he sees coming, but a player who appears within 3 s
  while he turns round on a 7 m road finds him across it.
* Frames of 0.25 s at 70 m/s on the banked oval throw him off the road; up to 0.05 s changes nothing.
* After the finish he brakes at up to about 4 m/s2 on the road (up to 9 where a bend follows the line) and rolls out on the
  left. On the 7 m wide streets a car that follows him along the left edge without steering or braking hits him, 8 to 26 m/s
  in the bench.
* `graceAfterFirst` of the referee decides over slow cars: with 400 s a skill 0.3 kei car misses eight laps of the ring by
  12 s behind a skill 0.9 super car, and is retired by the race, not by its driver.
* He does not defend, does not use the slipstream on purpose and does not know kerbs.
* Skill values and thresholds are judgement, fitted to the reference times, not measurements of people.

In the headless stand-in, 24 s from shortly before green, idle players in the first places, then one who drives (skill 0.2,
by touch), then opponents. NOT RUN IN STUDIO.

| Event | 1 idle: opponents away | 2 idle: opponents away | the driving player |
|---|---|---|---|
| town_circuit | 4 of 4 | 3 of 3 | away, no pause |
| river_sprint | 4 of 4 | 3 of 3 | away, no pause |
| ring_circuit | 4 of 4 | 3 of 3 | away, no pause |
| pass_run | 4 of 4 | 3 of 3 | away, no pause |

Checks: `luau -O2 --codegen tests/racing_ai.spec.luau`, `luau tests/race_opponents.spec.luau`,
`tests/headless/run.sh "opponents beginner" "opponents wiring" "opponents blocked pass_run" ...` (stand-in)
