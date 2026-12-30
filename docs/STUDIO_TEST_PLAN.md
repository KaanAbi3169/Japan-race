# Studio and device test plan

**Status of every step: NOT RUN IN STUDIO, NOT RUN ON A DEVICE.** The place was only built and type checked offline.
Fill in the last two columns while testing; a deviation is a finding, not a reason to edit the expected value.

Expected driving figures come from the offline simulation of the default car `tsurugane_yoiyami_rs`
(`src/vehicles/PerformanceData.luau`, source "simulated"). The HUD shows figures with source "measured".

## A. Preparation

Studio: build with `rojo build default.project.json -o build/redline.rbxl`, open it, View > Output, press Play (F5).
Phone: needs a published private place; publishing requires the owner's approval. Turn on
"Allow Mesh / Image APIs" (Experience Settings > Security), otherwise the placeholder body is expected.

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Open the place, look at Workspace | Gravity 35.02, PhysicsSteppingMethod Fixed, StreamingEnabled on, StreamingIntegrityMode PauseOutsideLoadedArea, radii 128 / 1024, PlayerScriptsUseInputActionSystem Enabled |  |  |
| 2 | Press Play, read Output (server) | `[world] 6053 parts in ... ms`, then `[chassis] ... match the spec`; no red errors |  |  |
| 3 | Watch the screen | Loading text names its step (server, track with a part count, car, release), then the car on the paddock; no walking character. If it stays, note the step; if it shows an error, copy the text |  |  |
| 4 | Stand still for 10 s | Car rests on its wheels without drifting, sinking or shaking; speed 0 |  |  |
| 5 | Read Output (client) | No `[client]` warning if the car has meshes, otherwise `DEV PLACEHOLDER body: <reason>` and a yellow label |  |  |

## B. Phone (first priority)

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Hold the phone in landscape | Game stays in landscape; cluster bottom centre, one panel top left, seven buttons top right |  |  |
| 2 | Look for overlaps with notch, Roblox menu and thumbs | None; every text readable at arm's length |  |  |
| 3 | Slide the left thumb on the steering strip | Red marker follows; wheels steer the same way, proportionally; centre on release |  |  |
| 4 | Slide off the strip while steering | Steering keeps following the finger |  |  |
| 5 | Hold GAS and steer at the same time | Both work together |  |  |
| 6 | Press the lower and the upper end of GAS | About 25 % and 100 % throttle |  |  |
| 7 | BRAKE to standstill and keep holding | Stops, about 0.25 s later R, then drives backwards; GAS brakes first, then goes forward |  |  |
| 8 | P while turning at 50 km/h | Rear steps out, P lamp red |  |  |
| 9 | DATA three times | Results, tires and condition, no panel |  |  |
| 10 | TEST | Next test station, car upright, damage kept, toast with its name |  |  |
| 11 | Lock the phone while on GAS, return | No stuck pedal |  |  |
| 12 | DATA until the condition panel shows | Last lines like `own=true anch=false age=0.00 pause=false dt=16.7ms F=... gnd=4 faults=0`; take a screenshot if the car does not move |  |  |
| 13 | Pair a gamepad or keyboard, use it, then touch the screen | Touch controls disappear, then come back on the first touch |  |  |
| 14 | Slide one finger off GAS and press GAS with another | The new finger drives the pedal, nothing stays stuck; no Roblox joystick or jump button |  |  |
| 15 | Memory in the performance overlay after joining; note the persistent part count of the `[world]` line | Baseline for deciding whether the 4,653 persistent parts must be reduced |  |  |
| 16 | Frame rate, 5 min on the oval (Shift+F5 in Studio device emulation or the performance overlay) | 60 fps wanted, 30 fps minimum; memory stable |  |  |
| 17 | Set language to German and Japanese | All HUD and sign texts follow, nothing cut off |  |  |

### Garage, races and saving

A new player starts with the Kobune Hiyori and little money. Data stores need a published place.

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | MENU, look at all five tabs, scroll the lists with a finger | Every row readable, no text cut off, list scrolls, car gets no input |  |  |
| 2 | Races, join the quarter mile, wait | Countdown on screen, car is put on the strip and held, GO, result with time and prize |  |  |
| 3 | Race on the oval, miss a gate, drive back through it | Text says so, race goes on |  |  |
| 4 | Crash, then Workshop, repair | Price as shown is taken, bars full, car drives straight |  |  |
| 5 | Install a part, then remove it | Car is rebuilt in the paddock within 2 s, part refunded at 40 % |  |  |
| 6 | Leave the game, join again | Money, cars, parts and damage as before |  |  |
| 7 | Leave and join another server at once | Profile loads after the first server has saved; nothing lost or doubled |  |  |

## C. Driving physics

Keyboard: W/S pedals, A/D steering, Space handbrake, E/Q shift, M manual, C camera, R upright, N/B station, L lights,
T assists. Gamepad: RT/LT, left stick, A handbrake, RB/LB shift, Y camera, D-pad.

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Dragstrip: full throttle from standstill to 100 km/h | 6.2 s (+-0.4) |  |  |
| 2 | Same run to 200 km/h | 100-200 in 12.2 s (+-1.0) |  |  |
| 3 | Same run over 402 m | 14.3 s (+-0.5) at about 175 km/h |  |  |
| 4 | Brake lane: from above 100 km/h, full brake | 39 m (+-3), ABS lamp flickers, car stays straight |  |  |
| 5 | Oval: full throttle | About 274 km/h (+-10); no bump where straight and banking meet |  |  |
| 6 | Oval: one complete lap | Lap 3.77 km is timed; reversing over the line gives no time |  |  |
| 7 | Skidpad: circle R50, raise speed slowly | Limit near 77 km/h (0.94 g); runs wide at the front |  |  |
| 8 | Slopes 5/10/20 %: stop, release, start | Rolls back when released, climbs under throttle |  |  |
| 9 | Rough road at 60 km/h | Wheels move visibly, body calmer than the wheels, no jumps |  |  |
| 10 | Gravel, snow, ice, wet: full brake from 50 km/h | Distances rise: wet, gravel, snow, ice |  |  |
| 11 | Assists off, full throttle in 2nd while turning | Spins; TC and ESC lamps stay dark |  |  |
| 12 | Manual: N, then Q at standstill | R engages; not while rolling forwards |  |  |
| 13 | Repeat step 1 with 30, 60 and 144 fps | Times within 2 % |  |  |

## D. Contacts and damage

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Crash lane: wall at about 50 km/h | Stops with a small rebound, no penetration; condition bars drop once; R keeps the damage |  |  |
| 2 | Scrape along a guard rail at 80 km/h | Slides along, not caught at posts or joints; damage builds up slowly |  |  |
| 3 | Drive over a kerb at 40 km/h, once squarely, once with the left wheels only | Wheels ride over it (kerbs of this track are flush); no or light damage, only on the wheels that touched it |  |  |
| 4 | Rollover pad | Car rolls, comes to rest; R puts it upright in the same place |  |  |
| 5 | After a front crash keep driving | Weaker cooling or steering according to the bars |  |  |
| 6 | TEST button / N | All bars back to full |  |  |
| 7 | Hit a wall with a script that blocks the Impact remote | Server applies a frontal impact by itself about 0.4 s later, on the side that was hit |  |  |
| 8 | Two clients (Test > Clients and Servers): off-centre car-to-car hit | Both cars are pushed and spun plausibly, both damaged, nobody gains speed; no `[movement]` correction for the car that was hit |  |  |
| 9 | Crash and press R within half a second | The damage of the crash is kept |  |  |
| 10 | Two clients: damage one car, look at it from the other | The same dents on both screens, see section H |  |  |

## E. Camera, visuals, server

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Cycle the four cameras | Chase, hood, bumper, cockpit; no body parts in front of the lens in hood and bumper view |  |  |
| 2 | Back the car against a wall in chase view | Camera moves in, not through the wall |  |  |
| 3 | Turn on Reduce Motion in the Roblox settings | Constant field of view, level horizon in on-board views |  |  |
| 4 | Watch wheels, brake lights, headlights | Wheels roll at road speed, steer, travel; lights react at once |  |  |
| 5 | Two clients: watch the other car | Moves smoothly, wheels turn and steer, lights match |  |  |
| 6 | Client console: set the root CFrame 300 m away | Output `[movement] ... correct`, the client moves its car back to the frame the server sent and keeps driving from there, toast; a third time within about a minute: held for 3 s |  |  |
| 7 | Drive normally for 10 min incl. crashes and jumps | No `[movement] ... correct` or `hold` line |  |  |
| 8 | Press R quickly ten times | At most three resets, then one every 2 s |  |  |
| 9 | Server console: destroy the part `Belly` of a car | The car disappears; a new one appears at the latest 5 s later and the driver can drive it with the same assists |  |  |
| 10 | Drive fast to the far end of the oval on a poor connection | If the game pauses for streaming, the car waits and continues; no `[movement]` correction |  |  |
| 11 | Leave and rejoin | Old car disappears, new one on the paddock |  |  |
| 12 | Mountain pass near the lookout: outer wheels on the verge at about 35 km/h, both sides, several times | The car never stops at a seam; in the offline stand-in it sometimes does |  |  |

## F. Engine assumptions to confirm first

These come from documentation or type definitions and decide whether everything above can work:

1. The driver's client simulates the car once it is not anchored. The code no longer depends on `BasePart.ReceiveAge`;
   the value is only shown in the DATA line and should be 0 there.
2. `VectorForce` and `Torque` values set locally by the network owner act on the car.
3. `AssemblyMass`, centre of mass and inertia follow the invisible root box; massless shell parts add nothing.
4. The rendered `root.CFrame` is interpolated with fixed stepping; otherwise fast driving looks jerky.
5. `EditableMesh` loads on the owner's phone within its memory budget.
6. `Player.GameplayPaused` is true on the client while streaming pauses the game, and forces stop meanwhile.
7. After the server moved the car, the client's own pivot to the sent frame wins; the car does not jump back.
8. `PlayerScriptsUseInputActionSystem` and `GuiService.TouchControlsEnabled = false` do not disable the game's own touch input.

## G. Streaming (`docs/world-design/streaming.md`)

World `district`. Shift+F3 (in Studio Ctrl+Shift+F3), then Shift+1 until the Streaming panel shows. Slow connection: Studio
Settings > Network > Incoming Replication Lag, or a phone on a throttled connection.

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Join, watch the loading screen | Part count rises to the total, then the car on the garage yard; never a fall. Note the seconds and the client memory |  |  |
| 2 | Join in the first seconds of a server, TEST to the summit at once | The car stands, "Loading the road and the ground around you…", then drives; terrain all around. Output has no `released without all terrain` |  |  |
| 3 | TEST through all stations on a slow connection | The car always waits visibly and never sinks; note the longest wait |  |  |
| 4 | Reset and correction with everything loaded | Drives again after well under a second; no flicker of the text |  |  |
| 5 | Race start on a slow connection | Starts at green if the ground is there, otherwise as soon as it is |  |  |
| 6 | Client: read `GameplayPaused` while the anchored car stands in a region that is not loaded | Note the value; the code works with both |  |  |
| 7 | Drive to a region just before the server writes its terrain | Terrain appears without leaving the region; note the delay |  |  |
| 8 | Fastest car along the bypass at full speed, Streaming panel open | Road without gaps, loaded regions at least 270 m ahead, no pause, no `[streaming]` warning |  |  |
| 9 | Same on the phone; client memory before, during and 1 min after a lap of the map | Note all three; with `StreamOutBehavior` Opportunistic it returns to within 10 % of the first |  |  |
| 10 | Leave the road at speed on a slow connection | Pause with the text, then the car goes on; no fall |  |  |
| 11 | Two devices: press RESET on the road, switch the app at once, drive the other car there after 15 s | The other car passes through the waiting one; after coming back it is solid and drives |  |  |
| 12 | During any pause look for the notice of the engine | Only the text of the game shows |  |  |

## H. Dents (`docs/vehicle-design/deformation.md`)

Needs "Allow Mesh / Image APIs" in Studio. Studio has no memory limit for editable meshes: rows 7 to 9 need a phone.

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Hit a wall at 20, 50 and 100 km/h with the front, one corner, the side and the rear | Looks like bent sheet metal; no holes, no black or flickering faces, creases sharp; compare with the offline pictures |  |  |
| 2 | Look at wheels and cabin after each hit | No metal in the wheels at full lock and full travel, none in the seats; lamps and number plates whole |  |  |
| 3 | Two clients, crash one car, take the same view on both | Same shape; also for a client that joins after the crash |  |  |
| 4 | Repair with TEST / N | Car exactly as before the crash, on both clients |  |  |
| 5 | Same crash at the same speed with the script `ClientMain` view disabled and enabled | Same path and same damage: the picture does not change the driving |  |  |
| 6 | MicroProfiler during a hard hit | No frame longer than before by more than about 5 ms; note the longest call of `CreateDataModelContentAsync` and `CreateMeshPartAsync` |  |  |
| 7 | Phone: 1, 4 and 8 damaged cars side by side | No refusal (panels only discoloured); note frame rate and memory |  |  |
| 8 | Phone: 50 times crash and repair | Memory returns to about the starting value |  |  |
| 9 | Switch the mesh API off, restart, crash | Panels pushed in and discoloured or box car with shorter boxes; no error in the output |  |  |
| 10 | Drive 100 m away from a damaged car and back | Dents gone unnoticed in the distance, back when near |  |  |

## Kerbs

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Scrape along the kerb of the town circuit at 30, 60 and 90 km/h for 200 m, each side of the street | The wheels climb the kerb or the car slides along, no sudden stop at the joints of the pavement. If it does stop: put car bodies and pavement into collision groups that do not touch |  |  |

## Vegetation (`docs/world-design/vegetation.md`)

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Phone: drive the pass at full speed, MicroProfiler or frame rate shown | No hitch when plants appear; note frame rate and memory with and without plants |  |  |
| 2 | Phone: the same drive, look at the roadside | No solid trunk is ever invisible; a trunk may stand without its crown for a moment |  |  |
| 3 | Look at the mountain from the west street, low and high graphics level | Dark green forest, no floating pieces, slate of the far forest does not look like rock |  |  |
| 4 | Join on a slow connection | Plants arrive after the road; note the time until the crowns stand |  |  |
| 5 | Switch the mesh API off, restart | Crowns are balls, one warning, no error |  |  |
| 6 | Leave the road into a trunk at 50 km/h, near the road and deep in the forest | The car stops; damage shows; no refusal of the position |  |  |

## Police (`POLICE_SYSTEM.md`)

Set the workspace attribute `Police` to true, `Traffic` to false for rows 1 to 4. A patrol is met on the bypass or the arterial roads.

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Race past a patrol at 110 km/h on the bypass, pull over when asked | Red lamps in the mirror, one notice, stop, held 4 s, 1 % of the cash (at most ¥5,000) once |  |  |
| 2 | Phone in landscape: read each notice in English, German, Japanese | Readable with the reason, at most three lines, covers no pedal, button, map or steering strip |  |  |
| 3 | Look at a unit at 5, 50 and 200 m by day and by night; switch on reduced motion in the settings of Roblox | Text and livery fictional; lamps in turn once a second; with reduced motion an even dark glow |  |  |
| 4 | Drive next to and behind a moving unit for a minute, also with 150 ms delay | Smooth, no jumps; note its turn on the road |  |  |
| 5 | Drive into a unit at walking pace, then at 50 km/h | First it stands like a wall and drives on; then both cars are damaged, the unit stays as a wreck, level 3. Scraping along it leaves it on the road |  |  |
| 6 | Get away through the town; stay out of sight until the notice | The search ends within 60 to 180 s, no unit drives straight to a hidden car |  |  |
| 7 | Reset, change the car, enter a race and leave the game, each with an open case | One bill each time; after joining again the money is what the notice said |  |  |
| 8 | Two players bump into each other at 10 and 50 km/h in front of a patrol | Nobody is charged for it |  |  |
| 9 | 8 players with traffic, one at level 4, MicroProfiler on the server | Step of the police below 2 ms; note the worst |  |  |
| 10 | Race on a circuit while a patrol is there | No notice, no bill; no unit on the closed streets from the grid on, units wait or turn at the barriers |  |  |
| 11 | A friend pushes you into a unit, once hard and once slowly, with real delay | You pay nothing and get no notice; note every case in which you do |  |  |
| 12 | Reset with a unit beside and right on your car | The unit stays; the car stands until it has gone, then it is solid |  |  |
