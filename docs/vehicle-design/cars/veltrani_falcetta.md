# Veltrani Falcetta

2020, exotic class, mid engine, rear drive. Numbers: `tools/blender/designs/veltrani_falcetta.py`. State: modelled, version 0.1.0, NOT RUN IN STUDIO.

![sheet](veltrani_falcetta.webp)

## Character

A falcon that has already folded its wings. One arc rises from the beak over the driver and sinks to the tail without a corner: windscreen, roof and engine cover are the same line. The front wings stand up as crests on both sides of it. Behind each door three feathers lie over each other and let the air in. Everything open is open for a reason.

## Hard points

Metres, x right, y forward, z up. All agree with the catalogue within 1 cm.

| What | Value |
|---|---|
| Length, width, height | 4.52, 1.95, 1.16 (skin, without mirrors) |
| Wheelbase, track front / rear | 2.65, 1.67 / 1.63 |
| Nose, tail (y) | +2.345, -2.175; overhangs 1.020 and 0.850 |
| Tire radius, width front; rear | 0.336, 0.245; 0.352, 0.315 |
| Hubs, right side | (0.835, +1.325, 0.336), (0.815, -1.325, 0.352) |
| Wheel opening front | centre z 0.34, half width 0.392, height 0.397, squareness 2.35 |
| Wheel opening rear | centre z 0.356, half width 0.398, height 0.401, squareness 2.0 |
| Sill, ground clearance | 0.115, 0.1 |
| Windscreen foot, angle | (0, +1.150, 0.731), 21 deg from the horizontal, measured to the upper edge; the glass is curved |
| Highest point | y -0.31, z 1.161 |
| Driver, right-hand drive | x 0.35; hip (0.03, 0.22), eye (-0.25, 0.905), pedals (0.88, 0.23), wheel hub (0.35, 0.66) as (y, z) |
| Pivots | `door_R` (0.86, 0.74, 0.5), `hood` (0, 1.165, 0.7), `trunk` (0, -0.71, 1.11), `bumper_front` (0, 2.0, 0.3), `bumper_rear` (0, -1.9, 0.4) |
| Mirror centre | (1.0, 0.56, 0.9) |
| Front wheel lift | 69 mm up to the stop, rear 72 mm |

## Sections

Half width of the skin at height z, and its top on the centre line. The rounded nose and tail explain small values at the ends.

| y | top | z 0.3 | z 0.5 | z 0.7 | z 0.9 | z 1.1 |
|---|---|---|---|---|---|---|
| +2.23 | 0.497 | 0.593 | - | - | - | - |
| +1.89 | 0.592 | 0.912 | 0.886 | - | - | - |
| +1.32 | 0.682 | 0.969 | 0.975 | 0.973 | - | - |
| +0.76 | 0.900 | 0.920 | 0.926 | 0.907 | 0.051 | - |
| +0.00 | 1.138 | 0.884 | 0.845 | 0.873 | 0.673 | 0.419 |
| -0.76 | 1.128 | 0.930 | 0.936 | 0.917 | 0.606 | 0.348 |
| -1.32 | 1.031 | 0.969 | 0.975 | 0.973 | 0.498 | - |
| -1.80 | 0.921 | 0.940 | 0.944 | 0.924 | 0.321 | - |
| -2.05 | 0.857 | - | 0.678 | 0.829 | - | - |

## Panels

* Two doors with a swept rear edge that is also the first feather. Normal hinges at the front.
* `hood` is the round lid in the nose, hinge at the rear edge. `trunk` is the engine cover, hinge in front, with **one** pane that narrows from 0.60 m behind the roof to 0.20 m at the tail. No slats, no ribs.
* Bumpers end at the wheel openings; the feathers are openings in `body` with separate blades in `trim`.

## Lamps and fittings

**Binding for the modeller** are the outlines in the `.py` file: `FEATURES` holds every lamp, window, shut line and trim as points on the skin, `WHEEL` the arm widths as shares of the rim radius. Lamp centres, right side (x, y): (0.716, 1.900), (0.728, 1.811), (0.740, 1.722).

* Front: three separate barbs on each wing crest, each 130 x 40 mm with 30 mm of paint between them. They lie across the car, turned back by 35 deg, blunt inside and pointed outside, like the three feathers behind the door. The outer 36 mm of each barb is the indicator. The rear edge stands 18 mm up and carries a dark cap, so three lamps can be told apart from straight ahead.
* No grille: two low intakes with 220 mm of closed beak between them.
* Rear: two red feathers rise outwards from the middle, amber line below, dark mesh between.
* Exhaust: five pipes side by side like a pan flute, one per pair of cylinders: 80, 72, 64, 56 and 48 mm from left to right, 14 mm apart, all standing at z 0.355. Dark cut-out 420 mm wide whose upper edge falls to the right. Together they have 87 % of the area of three 90 mm pipes.
* Sill strip: a shallow curve, 34 mm higher at both ends than in the middle.
* Diffuser below the pipes.
* Mirrors on thin blades. Handles: a cut under the window edge. **Rear plate right of the pipes**, x 0.35 to 0.68.

**Wheel.** Seven thin arms swept backwards, mirrored left and right, central nut. Rim 494 mm in front, 517 mm at the rear.

**Colours.** Brass Reed `#A9812F`, Notte Violet `#33264A`, Raw Flute Silver `#B7BBBD`. The first is the default.

**Plate.** `REDLINE 330 / FA 54-20`, 330 x 165 mm, invented series.

## Changed while modelling

The numbers in the `.py` file are the current ones. Changed against the first sheet:

* The upper ends of the three feathers start 15 to 35 mm further back: the first one lay across the door seam.
* Wheel openings 7 mm (front) and 5 mm (rear) higher, so that the drawn tire does not graze the sheet at its stop.
* The engine cover ends in a seam of its own at y -2.04 to -2.07, in front of the tail edge, instead of running into the lamps.
* Rear plate 14 mm lower, badge 18 mm higher: both touched a neighbour.
* Screens, nose lid and engine cover are level on the centre line, no peak.
* The wheel has its central nut without wheel nuts around it.

## Interior

1. Dashboard as a thin wing that hangs free above the feet.
2. One large round engine-speed dial, two small ones beside it like valves of an instrument.
3. Wheel 350 mm, flat at the bottom, long fixed shift paddles in brass colour.
4. Shells with three overlapping pads, the feathers again.
5. Glass behind the seats: the engine is visible in the mirror.

## Recognition

Beyond 80 m by the lowest unbroken arc; at 40 m by the three feathers; from behind by the falling row of five pipes. Design target, not yet tested in the game.

## Originality

**May remind of:** An Italian or British mid-engine sports car.

1. No corner between windscreen, roof and engine cover.
2. Three separate blades instead of one side intake.
3. Three short barbs across each wing crest instead of one long swept lamp.
4. Exhaust and plate are not symmetrical: a falling row of five pipes, the plate to the right of it. One plain pane over the engine.

**Remaining risk.** Medium. Proportions of a mid-engine coupe leave little freedom, and the shadow alone could belong to several makers. The Yoiyami is also the nearest in our own list. The feathers, the barbs and the row of pipes carry the identity; do not simplify them in the distant model. From straight ahead the barbs were only about 10 mm high; their rear edge is raised now. How they look at night in the game is not checked.
