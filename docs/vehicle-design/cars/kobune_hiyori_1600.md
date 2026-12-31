# Kobune Hiyori 1600

1988, starter class, front engine, rear drive, sold used with 187,400 km. Numbers: `tools/blender/designs/kobune_hiyori_1600.py`. State: modelled, version 0.1.0, not reviewed. NOT RUN IN STUDIO.

![sheet](kobune_hiyori_1600.webp)

## Character

The car a harbour town learned to drive in: square, honest, a little tired. Everything is upright and folded by a ruler, and behind the rear door the whole shoulder drops by 12 cm, so the boot lies lower than the bonnet end of the cabin, like the after-deck of a boat. It should look cared for, not like a wreck: faded paint, clean glass.

## Hard points

Metres, x right, y forward, z up. All agree with the catalogue within 1 cm.

| What | Value |
|---|---|
| Length, width, height | 4.24, 1.65, 1.38 (skin, without mirrors) |
| Wheelbase, track front / rear | 2.45, 1.36 / 1.35 |
| Nose, tail (y) | +2.005, -2.235; overhangs 0.780 and 1.010 |
| Tire radius, width front; rear | 0.292, 0.175; 0.292, 0.175 |
| Hubs, right side | (0.680, +1.225, 0.292), (0.675, -1.225, 0.292) |
| Wheel opening front | centre z 0.3, half width 0.352, height 0.342, squareness 2.25 |
| Wheel opening rear | centre z 0.29, half width 0.35, height 0.318, squareness 2.6 |
| Sill, ground clearance | 0.205, 0.16 |
| Windscreen foot, angle | (0, +0.900, 0.882), 41 deg from the horizontal |
| Highest point | y -0.25, z 1.380 |
| Driver, right-hand drive | x 0.345; hip (-0.06, 0.43), eye (-0.15, 1.105), pedals (0.76, 0.29), wheel hub (0.33, 0.8) as (y, z) |
| Pivots | `door_R` (0.765, 0.77, 0.55), `door_rear_R` (0.765, -0.32, 0.55), `hood` (0, 0.935, 0.87), `trunk` (0, -1.48, 0.771), `bumper_front` (0, 1.8, 0.44), `bumper_rear` (0, -1.95, 0.44) |
| Mirror centre | (0.85, 0.64, 0.925) |
| Front wheel lift | 83 mm up to the stop, rear 87 mm |

## Sections

Half width of the skin at height z, and its top on the centre line. The rounded nose and tail explain small values at the ends.

| y | top | z 0.3 | z 0.5 | z 0.7 | z 0.9 | z 1.1 | z 1.3 |
|---|---|---|---|---|---|---|---|
| +1.88 | 0.808 | 0.800 | 0.808 | 0.753 | - | - | - |
| +1.67 | 0.828 | 0.805 | 0.811 | 0.796 | - | - | - |
| +1.23 | 0.856 | 0.816 | 0.822 | 0.803 | - | - | - |
| +0.71 | 1.047 | 0.807 | 0.821 | 0.805 | 0.718 | - | - |
| +0.00 | 1.378 | 0.808 | 0.816 | 0.806 | 0.734 | 0.684 | 0.626 |
| -0.71 | 1.372 | 0.808 | 0.814 | 0.805 | 0.731 | 0.680 | 0.622 |
| -1.23 | 1.208 | 0.816 | 0.822 | 0.803 | 0.708 | 0.653 | - |
| -1.78 | 0.771 | 0.813 | 0.819 | 0.790 | - | - | - |
| -2.11 | 0.766 | 0.798 | 0.806 | 0.764 | - | - | - |

## Panels

* Four doors. Front door 1.09 m long with an upright rear edge, rear door short, its lower corner cut by the wheel opening.
* Bonnet is a flat lid between two wing tops that stand 10 mm higher. Hinge at the rear edge.
* Boot lid takes the deck and the tail down to z 0.575. Bumpers are separate black boxes that stand 20 mm proud.

## Lamps and fittings

**Binding for the modeller** are the outlines in the `.py` file: `FEATURES` holds every lamp, window, shut line and trim as points on the skin, `WHEEL` the arm widths as shares of the rim radius. Lamp centres, right side (x, z): front (0.635, 0.660), rear (0.578, 0.638).

* Front: round-cornered squares 220 x 150 mm at the outer corners. The indicator sits below, in the bumper.
* Between the lamps closed sheet metal with one 40 mm slot. No grille.
* Rear: lying blocks 325 x 105 mm, amber strip near the top, white square inside. The plate sits in the bumper, as in front; the boot face between the lamps is plain.
* Side: black rubbing strip, 60 mm high, from wheel opening to wheel opening in one wave of 80 mm: middle at z 0.515 in the front door, 0.435 in the rear door. It stays between z 0.40 and 0.55 and meets the height of both bumpers.
* Windscreen and rear window: upper edges are arcs, level at the centre line.
* Mirrors: small flat black boxes on the door. Handles: black pull flaps. Exhaust: one 36 mm pipe on the right, points down.

**Wheel.** Steel disc, 10 round holes, plain hub cap, 4 nuts. Rim 359 mm. No alloy wheels as standard.

**Colours.** Ferry White `#E6E3D6`, Persimmon Rust `#A8492C`, Dusk Teal `#3F6266`. The first is the default.

**Plate.** `REDLINE 50 / HY 16-88`, 330 x 165 mm, invented series.

## Interior

1. Flat dashboard as one shelf over the full width, instruments in a square box.
2. Two round dials (speed, fuel and temperature), three warning lamps, radio slot.
3. Thin two-spoke wheel, 380 mm, long gear lever from the floor.
4. Cloth seats with low backs and separate head rests, bench behind.
5. Wear: shiny wheel rim, sun-bleached shelf, one replaced switch.

## Recognition

Beyond 80 m by the three separate boxes and the low stern; at 40 m by the step behind the rear door and the black wave; at night by the wide-set squares. Design target, not yet tested in the game.

## Originality

**May remind of:** A compact Japanese saloon or its coupe sister of the 1980s, or any three-box car from the same years.

1. The deck lies 12 cm below the belt; saloons of the time have it level or higher.
2. The rear window outline and the shoulder make the same step.
3. A rubbing strip in a wave instead of a straight one, no plate between the rear lamps.
4. No grille and no lamp panel: only a slot between two lamps at the corners.

**Remaining risk.** Highest of the seven in the plain side view: a small three-box car is a common shape, and many cars of that time had square lamps. The low stern and the waved strip are what separates it, so both must survive in the distant model. Never pair white with a black lower half, never add pop-up lamps.
