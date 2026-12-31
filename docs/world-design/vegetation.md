# Plants and ground cover of the first district

Code: `src/world/vegetation` (pure), `src/roblox/VegetationView.luau` (device), materials in `src/world/ground/Voxels.luau`
and `TerrainBuilder.luau`. Tests: `tests/world_vegetation.spec.luau`, planted defects in
`tests/world_vegetation_mutations.py`. **NOT RUN IN STUDIO.** Look and proportions were judged in Blender renders
(`tools/world/render_scene.py`), whose light and materials are not those of Roblox.

## What grows where

The season is spring as one remembers it: cherries bloom while the paddies are already flooded and planted.

| Place | Plants |
|---|---|
| Slopes steeper than 7.5 % or higher than 34 m | stands of about 115 m: dark cedar plantations, mixed forest (oak and beech shapes, wild cherry, more red pine above 150 m), clearings with young cedars and susuki grass |
| Lower half of the old lane | bamboo |
| Shrine | old cedars behind it, cherries at the front, azaleas |
| Station, river road | cherries, 32 in the whole district |
| Houses | clipped hedges or shrubs, one or two garden trees; farmhouses have a wind break of cedars |
| Flat land between the streets | paddies with banks 0.3 m wide, vegetable fields, kitchen gardens, single trees |
| River | shingle, reeds, meadow |
| Verges | tufts of grass; undergrowth where the forest meets the road |

`Land` works all this out on a grid of 2.24 m from roads, lots, buildings, rails, river, wires and signals. Heights come
from `Ground.height` (grid of 4.48 m); plants never change the shape of the ground, a road or a plot. Placement uses a hash
of the position, no random state: the same world on every server.

Materials: steep ground stays earth and rock, then grass (long), leafy grass (short, beside roads and houses, so that no
animated blade comes up through the pavement; also below broad-leaved trees), bare ground below cedars up to 16 m from a
road and in fields, mud in paddies, sand as shingle. Forest more than 40 m from the next road stands on "canopy": slate in
the dark green of crowns. Nobody drives there, and from afar the mountain is green where a device draws no trees. Slate is
used nowhere else, because a terrain material has one colour in the whole world.

## Rules for driving

| Rule | Value |
|---|---|
| Trunk to pavement, crown to pavement | at least 3 m, 0.4 m. No leaf reaches over a road at any height |
| Sight in bends | bypass 90 m, main country roads 75, pass 55, main streets 48, old lane 35, streets 32. The spec checks the stopping distance at the limit on a wet road |
| Junctions, crossings, signals | from the stop line along every other arm; 100 m along the rails; signals from 80 m |
| Run-outs | no trunk where a car leaves that does not follow the bend: 14 m (bypass) to 4 m (alley) or up to a guard rail |
| Wires, buildings, rails, river | no crown, no trunk |
| Lookout | crowns below a fall of 4.5 % towards the valley; the same outside of bends of the pass above falling ground, 130 m far |

What looks solid is solid: every trunk is a cylinder with damage class `tree`. Crowns, hedges, shrubs, reeds and
crops let cars through. The server only believes in obstacles it finds itself, therefore the trunks up to 14 m from
the pavement and those of all single trees are its parts. Deeper in the forest the device adds the trunks itself.

Trunks of the server stream up to 287 m and may stay longer. The device hides them (`Transparency`) beyond the range of
their crowns plus one square; they stay solid. Only the distance decides: near the camera they are visible even if the
crowns are not finished or failed, because nothing solid may be invisible where a car can come. They are shown outside of
the time budget, hiding them can wait.

**A crash into a trunk deeper than 14 m.** The server does not have this trunk, so it drops the device's claim
(`CarDamage`); nobody is refused or put back. The loss of speed is still noticed by the speed watch, which books a hit
against a wall. That is milder than a tree: at 15 m/s 0.35 frame damage instead of 1.00, and a loss below 6 m/s costs
nothing. Accepted: whoever is 14 m deep in a forest gains nothing by it.

## Three ways to the screen

| What | How | Why |
|---|---|---|
| Trunks near roads, paddy water, banks | parts of the server, streaming | must exist for the server; the persistent share does not grow |
| Everything else | the server sends positions once (5 bytes per plant), every device builds the squares (35.84 m) around its camera | the engine does not have to replicate 95 000 instances; phones can show less |
| Grass between the plants | `Terrain.Decoration`, length 0.2 | drawn by the engine, no instances |

The device makes 18 meshes itself (two each for cedar and bamboo, chosen by one bit of the plant) (`EditableMesh`, turned into fixed content, then freed). Parts with the same mesh and
material can be drawn together, the documentation does not say what different colours do to that. Colour is a part
property here because meshes carry one colour each.

From near to far: undergrowth and inner trunks, trees, pieces of forest up to about 45 m wide. A new stage is built before
the old one goes. Looking for squares and building them share 1.5 ms per frame, 3 ms while something
closer than 40 m is missing: a round over the squares near the camera
starts after every 5 m, a round over all of them after every 30 m, both from the camera outwards and interrupted at any
square. An error in a square removes its parts and leaves that stage empty until the camera has been away.

Every piece of forest is lowered until no corner of its lower edge is above the ground. Where that would sink it by more
than 30 % it is split. No piece reaches over water or a road.

The small tier is for devices with touch and without a mouse, also with a gamepad (`VegetationView.tier`).

| m from the camera | high | low |
|---|---|---|
| Undergrowth, inner trunks | 62 | 36, every second plant |
| Forest trees | 125 | 70 |
| Single trees | 280 | 290 |
| Small pieces of forest | 380 | 230 |
| Large pieces of forest | 1500 | 650 |

Without EditableMesh (switched off for the experience, or no memory) crowns are balls, small plants are missing, trunks
stay. One warning in the log.

## Budget

Measured by the spec along every road, plants only; culling by the camera is not counted.

| | high | low | limit |
|---|---|---|---|
| Parts, most / mean | 5787 / 3462 | 2980 / 1304 | 7000 / 3000 |
| Triangles, most | 206 000 | 91 000 | 230 000 / 100 000 |

* Parts include hidden trunks of the server, triangles do not.
* One round near the camera: 0.24 ms (low) and 0.34 ms (high) interpreted on the build machine, spread over frames. Before,
  all squares were looked at in one frame: 1.6 ms on average, 2.4 ms at most on the same machine. A phone is slower.
* Persistent parts: 12 599, as before. Streaming parts of the server: +5266 (4251 trunks, the rest paddies).
* Data: 931 kB of text once per player in `ReplicatedStorage`, 690 kB in memory after decoding.
* Server: about 1 s more to compute the world in the `luau` CLI.

## Open

* Studio and devices: frame time, draw calls, memory, the time a joining phone needs for the text, how terrain grass looks
  at the verge, colours of the materials, above all whether slate passes for crowns from afar.
* A town view from the lookout does not exist: the shoulder of the mountain itself hides everything below a fall of 5
  to 7 %, the town lies at 16 %. A spot 60 to 90 m further down the slope would see it.
* The terrain is coarser on low graphics levels; far pieces of forest then may show their lower edge.
* No wind, no seasons, no falling trees: a trunk withstands every car.
* Not covered by a test: the camera turns back while the trunks of a square are being hidden (`hideTrunks` stops then).
