# Kaltenrode Markgraf V8

2021, performance saloon, front engine, all-wheel drive. Numbers: `tools/blender/designs/kaltenrode_markgraf_v8.py`. State: modelled, version 0.1.0 (`docs/VEHICLE_ASSET_PIPELINE.md`). NOT RUN IN STUDIO.

![sheet](kaltenrode_markgraf_v8.webp)

## Character

An express train that happens to have a boot. The front is one closed, almost upright plate, the waist is a rail at exactly 0.88 m from the front to the rear lamp, and the side windows form a level band whose end is cut parallel to the rear window, like the slanted end of an express railcar. It does not look angry. It looks as if it will still be doing this speed in three hours.

## Hard points

Metres, x right, y forward, z up. All agree with the catalogue within 1 cm.

| What | Value |
|---|---|
| Length, width, height | 5.02, 1.91, 1.46 (skin, without mirrors) |
| Wheelbase, track front / rear | 2.98, 1.64 / 1.65 |
| Nose, tail (y) | +2.390, -2.630; overhangs 0.900 and 1.140 |
| Tire radius, width front; rear | 0.349, 0.265; 0.349, 0.285 (**draw the rear 0.262 wide**) |
| Hubs, right side | (0.820, +1.490, 0.349), (0.825, -1.490, 0.349) |
| Wheel opening front | centre z 0.352, half width 0.402, height 0.398, squareness 2.6 |
| Wheel opening rear | centre z 0.352, half width 0.402, height 0.398, squareness 2.6 |
| Sill, ground clearance | 0.175, 0.13 |
| Windscreen foot, angle | (0, +1.050, 1.000), 34 deg from the horizontal |
| Roof at y -1.2 | z 1.375; the rear window lies at 33 deg from the horizontal |
| Highest point | y -0.30, z 1.460 |
| Driver, right-hand drive | x 0.385; hip (-0.08, 0.43), eye (-0.2, 1.145), pedals (0.79, 0.26), wheel hub (0.32, 0.83) as (y, z) |
| Pivots | `door_R` (0.88, 0.955, 0.6), `door_rear_R` (0.88, -0.34, 0.6), `hood` (0, 1.055, 0.985), `trunk` (0, -2.17, 1.01), `bumper_front` (0, 2.1, 0.4), `bumper_rear` (0, -2.25, 0.42) |
| Mirror centre | (1.005, 0.76, 1.07) |
| Front wheel lift | 74 mm up to the stop, rear 82 mm |

**Rear tire.** The mesh is drawn 0.262 m wide, physics keeps 0.285 m. The wider tire would stand 5 mm outside half the body width. The difference is only in the picture; do not change the catalogue.

## Sections

Half width of the skin at height z, and its top on the centre line. The rounded nose and tail explain small values at the ends.

| y | top | z 0.3 | z 0.5 | z 0.7 | z 0.9 | z 1.1 | z 1.3 |
|---|---|---|---|---|---|---|---|
| +2.27 | 0.935 | 0.797 | 0.836 | 0.835 | 0.610 | - | - |
| +1.99 | 0.979 | 0.911 | 0.921 | 0.923 | 0.862 | - | - |
| +1.49 | 1.006 | 0.941 | 0.952 | 0.954 | 0.919 | - | - |
| +0.84 | 1.142 | 0.918 | 0.929 | 0.934 | 0.925 | 0.603 | - |
| +0.00 | 1.454 | 0.916 | 0.927 | 0.932 | 0.924 | 0.777 | 0.672 |
| -0.84 | 1.431 | 0.918 | 0.929 | 0.934 | 0.927 | 0.775 | 0.670 |
| -1.49 | 1.316 | 0.941 | 0.952 | 0.954 | 0.929 | 0.738 | 0.404 |
| -2.11 | 1.035 | 0.905 | 0.916 | 0.918 | 0.913 | - | - |
| -2.51 | 1.034 | 0.703 | 0.861 | 0.865 | 0.839 | - | - |

## Panels

* Four doors, front 1.30 m, rear 0.95 m, plus a fixed window behind them. Its rear edge leans at 33 deg, parallel to the rear window.
* Bonnet with one flat raised field 0.80 m wide, edges parallel. Hinge at the rear edge.
* Short boot lid, `trunk` includes the tail panel between the lamps down to z 0.64.

## Lamps and fittings

**Binding for the modeller** are the outlines in the `.py` file: `FEATURES` holds every lamp, window, shut line and trim as points on the skin, `WHEEL` the arm widths as shares of the rim radius. Lamp centres, right side (x, z): main light (0.660, 0.813), L from (0.838, 0.860) down to (0.578, 0.620).

* Front: dark slot with a flat light 330 x 100 mm; around its outer corner the L, leg 38 mm wide and only 240 mm high, foot 260 mm inwards at the bottom, 32 mm high: the foot is longer than the leg. The L ends 20 mm above the shut line of the bumper (z 0.600) and never crosses it. Part of the leg is the indicator.
* No grille. One intake 1.66 m wide and 0.20 m high below z 0.42 with a thin bright bar.
* Rear: the L turned over: arm 350 mm on top, leg 265 mm outside, amber line under the arm.
* Mirrors on the door, body colour. Handles flush. Exhaust: two 80 mm pipes per side in a dark strip.

**Wheel.** Six pairs of straight bars, 5 nuts. Rim 527 mm.

**Colours.** Gauge Grey `#59626A`, Signal Box Green `#24433A`, Level Crossing White `#DDE1E2`. The first is the default.

**Plate.** `REDLINE 330 / MG 44-21`, 330 x 165 mm, invented series.

**As built.** The rear doors end in the wheel opening instead of beside it, their upper rear corner steps forward below the fixed window. The front doors have a cut upper front corner, else 2 cm of metal would stay below the windscreen. The boot lid runs over the rear edge and above the lamp. The vent behind the front wheel and the sill are glued on. The upper edge of the rear window is one arc, level at the centre line (z 1.328 there, 1.310 at the corners); so is that of the windscreen (1.394 and 1.372).

## Interior

1. Dashboard as a level beam from door to door at the height of the rail.
2. Two rectangular screens in one straight frame, no curve.
3. Wheel with a square hub, 370 mm; small gear switch on the tunnel.
4. Four single-looking seats with upright seams, head rests as blocks.
5. Dark cloth and satin metal; one amber line of light under the beam.

## Recognition

Beyond 80 m by length, level waist and six windows; at 40 m by the closed face; at night by the two L. Design target, not yet tested in the game.

## Originality

**May remind of:** A large German or American performance saloon, or a formal limousine.

1. Closed front without any grille mark; air only through the low intake.
2. Waist and window band exactly level; real rivals rise towards the rear.
3. Window band ends in one straight cut parallel to the rear window, no kink, no curl.
4. The L of the front lamp lies more than it stands: foot 260 mm, leg 240 mm.

**Remaining risk.** Medium. Upright lamp legs are the mark of an American luxury maker; the inward foot and the horizontal main lamp must stay dominant. From the side it remains a long saloon with six windows, a common shape in its class; the closed face and the level rail have to carry it.
