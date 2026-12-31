# Streaming of the world

Task T-05-05. Code: `src/world/streaming` (pure), `src/client/streaming/GroundWatch.luau`, hooks in `GameServer`,
`ClientMain` and `TerrainBuilder`. **NOT RUN IN STUDIO.** Figures marked "model" come from the headless stand-in, whose
connection speed and region size are assumptions.

## What the engine documents

Read on 2026-12-29 at https://create.roblox.com/docs. S = `workspace/streaming`, T = `workspace/streaming/techniques`,
P = `reference/engine/classes/Player`, W = `reference/engine/classes/Workspace`, E = `reference/engine/enums/...`.

| Topic | Documented | Page |
|---|---|---|
| `StreamingMinRadius` | Studs around the replication focus that stream in with the highest priority; never streamed out. Default and recommendation 64, we use 128 (35.8 m) | S, W |
| `StreamingTargetRadius` | Largest distance at which content streams in, default 1024 (287 m). The engine may keep more, memory permitting | S, W |
| `StreamingIntegrityMode` `PauseOutsideLoadedArea` | Simulation of the replication focus is paused while any part of its bounding box is outside of a streamed-in area; sets `Player.GameplayPaused` | E `StreamingIntegrityMode` |
| `ModelStreamingMode` `Persistent` | Sent as a complete unit soon after joining, before `PersistentLoaded`; never streamed out. "Very rare circumstances", overuse may cost performance | S, E `ModelStreamingMode` |
| `PersistentPerPlayer` | The same for players added with `AddPersistentPlayer`, `Atomic` for others | S |
| `ModelStreamingBehavior` | Only affects default/nonatomic models. `Improved`: such a model with parts is sent when one of its parts is due, not while joining | E `ModelStreamingBehavior` |
| `StreamOutBehavior` | `LowMemory` (what the streaming guide calls the default): removes only when memory is short. `Opportunistic`: also removes what is significantly outside of the target radius | S, E `StreamOutBehavior` |
| `ReplicationFocus` | Part the streaming is centred on, set by the server; `nil` = the character | P |
| `RequestStreamAroundAsync(position, timeOut)` | Yields. Asks for regions (**parts and terrain**) around a place, temporary, **no guarantee**; abandoned when the client is low on memory. After success the minimum radius around the place should be present (T) | P, T |
| Physics | Client-side simulation only happens in streamed areas, **even for persistent models** | S |
| Waiting for the map | A client without a focus that waits for spatial parts waits for ever; `DataModel.Loaded` says nothing about persistent models | T, W |

Not documented, so only Studio can show it: size of a region, transfer rate, whether terrain written by the server into
a region that has already arrived follows at once, whether `GameplayPaused` also becomes true for an anchored focus,
memory of the persistent parts.

## Decisions

* **Everything a car can hit is persistent, except trunks** (12 600 parts: road facets, kerbs, verges, barriers, walls). The road
  therefore exists at any distance ahead, at any speed, and nothing depends on the transfer rate while driving. The
  documentation advises against many persistent parts; the reason to accept it is that the target radius is only 3.2 s
  at 90 m/s, before any transfer time, and a missing road means a fall. Price: a longer loading screen and
  constant memory. 11 571 of the 12 599 persistent parts are surfaces, so that is where a saving has to come from if a
  device cannot hold them: verges (2 699) and sidewalks (2 382) away from the lanes could stream (the engine pauses a car
  before it enters a region without them), or neighbouring facets could be merged. Buildings and walls are only about
  1 000 parts.
* **Markings, props, trunks and terrain stream.** A trunk stands at least 3 m beside the road and nobody falls if it is
  late; plants without a trunk are built by the device (`vegetation.md`). They need no grouping: loose parts stream one by one, and there are no nonatomic
  models that `ModelStreamingBehavior.Improved` could help.
* **No extra replication focus.** Each one costs the server like another player (S). Requests ahead are temporary.

## Release of a car

Wherever the server puts a car (first spawn, TEST button, reset, correction, race grid, making room), it stands anchored.
Both machines count with the same rays (`Release.count`): ground under the four wheels, and terrain below nine points (the
place and a circle of 30 m, inside of the minimum radius).

| State | Car |
|---|---|
| Device sees as many wheels on ground and as much terrain as the server, and the server has all its terrain | drives |
| Terrain missing on either side | waits, at most 10 s, then drives with a warning in the log that names all counts; if its region has not arrived the engine pauses it |
| Road missing on the device, or no report (app in the background, manipulated client) | waits without limit; one warning after 10 s. From then on three wheels are enough, and the car is a ghost: not solid, unknown to traffic. When its ground is there it becomes solid as soon as no other car is inside; after 10 s with somebody inside it goes to the first station |
| No ground even on the server after 10 s | error in the log, moved to the first station |

A hold (race start, violations) and the wait must both be over. The loading screen, later the line above the
middle of the screen, says "Loading the road and the ground around you…" (`state.wait_ground`), also while the engine
pauses the car. A false report only harms its sender: the car falls on his own machine and the server corrects it.

The device looks every 0.2 s, the server at once when a report arrives. A reset with everything in place takes one round trip
and a few frames longer than before. Another placement within 5 m goes on with the same wait, so resets do not prolong it.

Races: from entering the list until the start the server asks every 2 s for the ground of the grid. Whoever still waits at
green has 15 s to the start line from his release, but at most 25 s after green, and gets no pause for it.

## While driving

Every 0.5 s above 25 m/s the server requests the surroundings of the point 4 s ahead (`LookAhead`): along the lane, straight on
through junctions, beside the streets as the crow flies. Only one request of a player runs at a time, for 2 s at most; on a
slow connection the point moves out to 5.5 s accordingly, and between the requested areas only the target radius helps.
A placement that comes meanwhile is remembered and asked for next. This serves terrain and decoration; the road is
already there. Positions come from the driver's device: more than 10 km away counts as no position.

## Writing the terrain

The server writes 1 184 pieces of 72 x 72 m during its first minute, always the piece nearest to a car or to its
look-ahead point (`Order`), otherwise near the garage. Until a piece is written, a car that leaves the road there has no
ground: the engine counts an empty region as loaded and does not pause.

## Results (model, stand-in, not the engine)

| Scenario | Result |
|---|---|
| Road model of the garage 5 s late | released after 5.5 s, road under four wheels, terrain at all nine points |
| Jump to the summit while the server still writes the terrain, 4 regions per s | released after 0.9 s, no sinking |
| 90 m/s over 4.1 km, 10 regions per s | road ahead without a gap; terrain at least 3 s ahead with the server's own requests (95, up to 369 m ahead); no pause |
| Device silent after RESET | solid for 10 s, then another car drives through at full speed; solid again when it reports and the place is free |
| Race, one driver without ground | the other starts at green; he is released 6 s after green and has 8 s from then on to touch the accelerator (again, if another car was taken off the grid meanwhile) |
| Regions held, before / at most / after | 68 / 88 / 68, with removal beyond 1.25 target radii |

## Settings and advice

* `default.project.json`: `"StreamOutBehavior": "Opportunistic"` is set. Without it memory is only freed when it is short, so "memory
  returns to baseline" cannot be expected. The effects that keep the look of parts (`WetRoad`, `Lamps`, `Cover`) already
  handle parts that leave and come back.
* `StreamingMinRadius` should stay at 128: `Release.RADIUS` relies on more than 107 studs.
* Routes: the mountain pass hides its surroundings best; a straight of more than 300 m in open ground shows the edge of the
  terrain. Place hills, cuttings or a tunnel mouth at the end of such straights.
