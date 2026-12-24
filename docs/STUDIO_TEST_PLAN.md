# Studio and device test plan

**Status of every step: NOT RUN IN STUDIO, NOT RUN ON A DEVICE.** The place was only built and type checked offline.
Fill in the last two columns while testing; a deviation is a finding, not a reason to edit the expected value.

Expected driving figures come from the offline simulation of the default car `tsurugane_setsuna_rs`
(`src/vehicles/PerformanceData.luau`, source "simulated"). The HUD shows figures with source "measured".

## A. Preparation

Studio: build with `rojo build default.project.json -o build/redline.rbxl`, open it, View > Output, press Play (F5).
Phone: needs a published private place; publishing requires the owner's approval. Turn on
"Allow Mesh / Image APIs" (Experience Settings > Security), otherwise the placeholder body is expected.

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Open the place, look at Workspace | Gravity 35.02, PhysicsSteppingMethod Fixed, StreamingEnabled on |  |  |
| 2 | Press Play, read Output (server) | `[world] 6053 parts in ... ms`, then `[chassis] ... match the spec`; no red errors |  |  |
| 3 | Watch the screen | Loading text, then the car on the paddock; no walking character |  |  |
| 4 | Stand still for 10 s | Car rests on its wheels without drifting, sinking or shaking; speed 0 |  |  |
| 5 | Read Output (client) | No `[client]` warning if the car has meshes, otherwise `DEV PLACEHOLDER body: <reason>` and a yellow label |  |  |

## B. Phone (first priority)

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Hold the phone in landscape | Game stays in landscape; cluster bottom centre, one panel top left, six buttons top right |  |  |
| 2 | Look for overlaps with notch, Roblox menu and thumbs | None; every text readable at arm's length |  |  |
| 3 | Slide the left thumb on the steering strip | Red marker follows; wheels steer the same way, proportionally; centre on release |  |  |
| 4 | Slide off the strip while steering | Steering keeps following the finger |  |  |
| 5 | Hold GAS and steer at the same time | Both work together |  |  |
| 6 | Press the lower and the upper end of GAS | About 25 % and 100 % throttle |  |  |
| 7 | BRAKE to standstill and keep holding | Stops, about 0.25 s later R, then drives backwards; GAS brakes first, then goes forward |  |  |
| 8 | P while turning at 50 km/h | Rear steps out, P lamp red |  |  |
| 9 | DATA three times | Results, tires and condition, no panel |  |  |
| 10 | TEST | Next test station, car upright and repaired, toast with its name |  |  |
| 11 | Lock the phone while on GAS, return | No stuck pedal |  |  |
| 12 | Frame rate, 5 min on the oval (Shift+F5 in Studio device emulation or the performance overlay) | 60 fps wanted, 30 fps minimum; memory stable |  |  |
| 13 | Set language to German and Japanese | All HUD and sign texts follow, nothing cut off |  |  |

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
| 3 | Drive over a kerb at 40 km/h | Wheels ride over it; at most light damage |  |  |
| 4 | Rollover pad | Car rolls, comes to rest; R puts it upright in the same place |  |  |
| 5 | After a front crash keep driving | Weaker cooling or steering according to the bars |  |  |
| 6 | TEST button / N | All bars back to full |  |  |
| 7 | Hit a wall with a script that blocks the Impact remote | Server applies a frontal impact by itself about 0.3 s later |  |  |
| 8 | Two clients (Test > Clients and Servers): off-centre car-to-car hit | Both cars are pushed and spun plausibly, both damaged, nobody gains speed |  |  |

## E. Camera, visuals, server

| # | Do | Expected | Measured | OK? |
|---|---|---|---|---|
| 1 | Cycle the four cameras | Chase, hood, bumper, cockpit; no body parts in front of the lens in hood and bumper view |  |  |
| 2 | Back the car against a wall in chase view | Camera moves in, not through the wall |  |  |
| 3 | Turn on Reduce Motion in the Roblox settings | Constant field of view, level horizon in on-board views |  |  |
| 4 | Watch wheels, brake lights, headlights | Wheels roll at road speed, steer, travel; lights react at once |  |  |
| 5 | Two clients: watch the other car | Moves smoothly, wheels turn and steer, lights match |  |  |
| 6 | Client console: set the root CFrame 300 m away | Output `[movement] ... correct`, car returns, toast; repeated: held for 3 s |  |  |
| 7 | Drive normally for 10 min incl. crashes and jumps | No `[movement] ... correct` or `hold` line |  |  |
| 8 | Press R quickly ten times | At most three resets, then one every 2 s |  |  |
| 9 | Leave and rejoin | Old car disappears, new one on the paddock |  |  |

## F. Engine assumptions to confirm first

These come from documentation or type definitions and decide whether everything above can work:

1. `BasePart.ReceiveAge` is 0 on the client that simulates the car (documented as hidden property).
2. `VectorForce` and `Torque` values set locally by the network owner act on the car.
3. `AssemblyMass`, centre of mass and inertia follow the invisible root box; massless shell parts add nothing.
4. The rendered `root.CFrame` is interpolated with fixed stepping; otherwise fast driving looks jerky.
5. `EditableMesh` loads on the owner's phone within its memory budget.
