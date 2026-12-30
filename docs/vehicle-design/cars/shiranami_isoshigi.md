# Shiranami Isoshigi

2018, track class, mid engine, rear drive, open two-seater. Numbers: `tools/blender/designs/shiranami_isoshigi.py`. State: design, not modelled.

![sheet](shiranami_isoshigi.webp)

## Character

A racing team's own club car with a licence plate. From above it is a tadpole: a bow as slim as a surfboard, a stern as wide as the tires. Behind the seats one wave rises from the deck, curls over the heads and points forwards; behind it follows a second, small one, the wing. The front wheels run in the open under thin wings that turn with them and run out into a pointed wave.

## Hard points

Metres, x right, y forward, z up. All agree with the catalogue within 1 cm.

| What | Value |
|---|---|
| Length, width, height | 3.62, 1.72, 1.06 (skin, without mirrors) |
| Wheelbase, track front / rear | 2.32, 1.46 / 1.45 |
| Nose, tail (y) | +1.820, -1.800; overhangs 0.660 and 0.640 |
| Tire radius, width front; rear | 0.285, 0.205; 0.3, 0.245 |
| Hubs, right side | (0.730, +1.160, 0.285), (0.725, -1.160, 0.300) |
| Wheel opening front | none, open wheel |
| Wheel opening rear | centre z 0.304, half width 0.346, height 0.35, squareness 2.0 |
| Sill, ground clearance | 0.11, 0.09 |
| Windscreen foot, angle | no windscreen; deflector foot (0, +0.455, 0.640), 61 deg from the horizontal, 115 mm high |
| Highest point | y -0.42, z 1.060 |
| Driver, right-hand drive | x 0.24; hip (-0.08, 0.165), eye (-0.345, 0.79), pedals (0.83, 0.23), wheel hub (0.225, 0.56) as (y, z) |
| Pivots | `side_R` (0.55, 0.0, 0.35), `hood` (0, 0.71, 0.58), `trunk` (0, -1.67, 0.7), `bumper_front` (0, 1.6, 0.25), `bumper_rear` (0, -1.65, 0.35) |
| Mirror centre | (0.62, 0.33, 0.8) |
| Front wheel lift | 64 mm up to the stop, rear 69 mm |

## Sections

Half width of the skin at height z, and its top on the centre line. The rounded nose and tail explain small values at the ends.

| y | top | z 0.3 | z 0.5 | z 0.7 | z 0.9 |
|---|---|---|---|---|---|
| +1.70 | 0.381 | 0.233 | - | - | - |
| +1.54 | 0.432 | 0.267 | - | - | - |
| +1.16 | 0.513 | 0.323 | 0.231 | - | - |
| +0.68 | 0.609 | 0.417 | 0.419 | - | - |
| +0.00 | 0.220 | 0.521 | 0.565 | - | - |
| -0.68 | 0.941 | 0.734 | 0.738 | - | 0.114 |
| -1.16 | 0.751 | 0.860 | 0.862 | 0.794 | - |
| -1.53 | 0.726 | 0.830 | 0.834 | 0.805 | - |
| -1.68 | 0.875 | - | 0.720 | 0.757 | - |

## Panels

* No doors. `side_R` and `side_L` are thin skins on the tub, with the number roundel; people climb in over them.
* `hood` is the lid on the bow, `trunk` the two-part engine cover on both sides of the wave.
* `bumper_front` is the nose tip with the blade, `bumper_rear` the lower tail. Hoop, wave and wing belong to `body`.
* Front wings: one curved sheet per wheel, `caliper_FL_wing` and `caliper_FR_wing`, so that they turn with the wheel but do not spin. They get no dents.
  Cross-section of a breaking wave: slow rise from the inside to a crest 30 mm high outside the middle, then a steep fall. Behind the wheel the sheet leaves the circle at 125 deg, narrows and ends in a point 474 mm behind the hub at z 0.405 (hub height + 120 mm), 150 mm further back than a plain cycle wing. At full lock the point stays 102 mm away from the tub.
  From straight ahead the wheel hides the point; there the crest makes the wing readable. From three quarters both show.
* Five open arms per side at the front, end points in `RODS`; material `metal_dark`.

## Lamps and fittings

**Binding for the modeller** are the outlines in the `.py` file: `FEATURES` holds every lamp, window, shut line and trim as points on the skin, `WHEEL` the arm widths as shares of the rim radius. Lamp centres, right side (x, z): front (0.150, 0.335), rear (0.635, 0.650).

* Front: two round lamps of 100 mm close together on the bow, one small slot below.
* Rear: one red wave line per side, amber bar below, black mesh over the full width.
* Mirrors on thin stalks, from the scuttle (0.470, 0.365, 0.600) to the housing (`STALKS`). Low deflector instead of a windscreen, 115 mm high.
* No handles. Exhaust: one 96 mm pipe on the right in the mesh.
* Front plate: right side only, centre (0.42, 1.66, 0.2425), on two stays above the blade (`PLATE_FRONT`).

**Wheel.** Eight straight thin arms, central nut. Rim 399 mm in front, 420 mm at the rear.

**Colours.** Foam White `#E9ECEA`, Tide Blue `#1F5C8B`, Buoy Orange `#D8602A`. The first is the default.

**Plate.** `REDLINE 330 / SG 20-18`, 330 x 165 mm, invented series.

## Interior

1. Bare tub, no dashboard: one crossbeam with a small display and shift lamps.
2. Small wheel with flat top and bottom, 280 mm, paddles for the sequential gearbox.
3. Two fixed shells with thin pads, six-point belts.
4. Four toggle switches, red master switch, extinguisher between the seats.
5. Floor with two grip strips; bolt heads and welds stay visible.

## Recognition

At any distance by the gap between the hoop and the bow: the only car one can look through. At night by two lamps close together. Design target, not yet tested in the game.

## Originality

**May remind of:** A light British or Austrian track car, or a classic sports racer.

1. One curling wave instead of a square cage or two humps.
2. Slim skinned bow and wide closed stern; neither bare tubes nor a long front bonnet.
3. The front wings end in a pointed wave instead of following the tire, and turn with the wheels; the number roundel is part of the body.

**Remaining risk.** Medium. Open front wheels with cycle wings always recall one British classic; the mid engine and the wide stern contradict it from the side and from above; from the front the crest on the wings and the two lamps close together have to do it.
