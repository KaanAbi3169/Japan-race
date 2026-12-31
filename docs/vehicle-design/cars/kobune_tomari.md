# Kobune Tomari 1.2

2019, city class, front engine, front drive. Numbers: `tools/blender/designs/kobune_tomari.py`. State: modelled, version 0.1.0 (`docs/VEHICLE_ASSET_PIPELINE.md`). NOT RUN IN STUDIO.

![sheet](kobune_tomari.webp)

## Character

A little boat for narrow streets. The lower body is a hull: its nose is furthest forward at lamp height and falls back towards the road, and a black waterline runs in one wave between the wheels. On it stands a wheelhouse with steep glass and a brow that shades the windscreen. It looks awake and friendly, never cute with eyelashes or a smile.

## Hard points

Metres, x right, y forward, z up. All agree with the catalogue within 1 cm.

| What | Value |
|---|---|
| Length, width, height | 3.68, 1.66, 1.50 (skin, without mirrors) |
| Wheelbase, track front / rear | 2.42, 1.45 / 1.44 |
| Nose, tail (y) | +1.930, -1.750; overhangs 0.720 and 0.540 |
| Tire radius, width front; rear | 0.287, 0.175; 0.287, 0.175 |
| Hubs, right side | (0.725, +1.210, 0.287), (0.720, -1.210, 0.287) |
| Wheel opening front | centre z 0.292, half width 0.342, height 0.344, squareness 2.45 |
| Wheel opening rear | centre z 0.292, half width 0.342, height 0.344, squareness 2.45 |
| Sill, ground clearance | 0.185, 0.15 |
| Windscreen foot, angle | (0, +1.085, 0.965), 50 deg from the horizontal |
| Highest point | y +0.33, z 1.500 |
| Driver, right-hand drive | x 0.345; hip (-0.15, 0.5), eye (-0.24, 1.185), pedals (0.7, 0.3), wheel hub (0.225, 0.86) as (y, z) |
| Pivots | `door_R` (0.76, 0.9, 0.55), `hood` (0, 1.13, 0.95), `trunk` (0, -1.62, 1.39), `bumper_front` (0, 1.7, 0.42), `bumper_rear` (0, -1.55, 0.42) |
| Mirror centre | (0.875, 0.66, 0.985) |
| Front wheel lift | 94 mm up to the stop, rear 102 mm |

## Sections

Half width of the skin at height z, and its top on the centre line. The rounded nose and tail explain small values at the ends.

| y | top | z 0.3 | z 0.5 | z 0.7 | z 0.9 | z 1.1 | z 1.3 |
|---|---|---|---|---|---|---|---|
| +1.81 | 0.878 | 0.588 | 0.732 | 0.758 | - | - | - |
| +1.62 | 0.915 | 0.795 | 0.801 | 0.797 | 0.412 | - | - |
| +1.21 | 0.961 | 0.816 | 0.830 | 0.820 | 0.733 | - | - |
| +0.70 | 1.478 | 0.797 | 0.813 | 0.805 | 0.758 | 0.711 | 0.654 |
| +0.00 | 1.497 | 0.794 | 0.805 | 0.801 | 0.767 | 0.724 | 0.673 |
| -0.70 | 1.474 | 0.799 | 0.808 | 0.805 | 0.763 | 0.718 | 0.667 |
| -1.21 | 1.446 | 0.816 | 0.830 | 0.820 | 0.790 | 0.697 | 0.646 |
| -1.53 | 1.423 | 0.806 | 0.821 | 0.799 | 0.783 | 0.676 | 0.624 |
| -1.63 | 1.402 | 0.755 | 0.787 | 0.780 | 0.750 | 0.558 | 0.393 |

## Panels

* Two long doors, 1.35 m. The lower edge of the rear side window rises by 60 mm towards the rear in one wave; no notch, no step.
* Short bonnet, shut line across the top, hinge at the rear edge.
* Tail door hinged at the roof, z 1.39, opens down to z 0.57. `trunk` is this door, its glass belongs to `glass`.

## Lamps and fittings

**Binding for the modeller** are the outlines in the `.py` file: `FEATURES` holds every lamp, window, shut line and trim as points on the skin, `WHEEL` the arm widths as shares of the rim radius. Lamp centres, right side (x, z): front (0.620, 0.735), rear (0.690, 0.823).

* Front: squares 220 x 155 mm with 55 mm corner radius, far apart. Thin amber bar below each.
* One closed face. Lower bumpers front and rear are black unpainted plastic, 150 mm high (front z 0.250 to 0.400, rear 0.260 to 0.410), from wheel opening to wheel opening. The boat-shaped air slot lies inside the front one. The black continues the waterline around the car.
* Rear: upright blocks 125 x 265 mm outside the tail door, amber square in the middle.
* Mirrors high and square with black caps, because they touch things. Handles: black bars. Exhaust: one small pipe on the left.

**Wheel.** Four broad flat arms, dark gaps, 4 nuts. Rim 390 mm.

**Colours.** Harbour Mint `#9CC9B8`, Lantern Yellow `#E3B23C`, Net Grey `#7C8488`. The first is the default.

**Plate.** `REDLINE 500 / TM 12-19`, 330 x 165 mm, invented series.

**As built.** The front bumper is the whole face: its shut line runs from the wheel opening into the lamp and goes on above it to the edge of the bonnet, so no line crosses the face. The rear bumper ends in the edge of the tail door. The black bands run on into the wheel openings, the amber square of the rear lamp reaches its outer edge. The exhaust hangs below the lip of the rear bumper (z 0.196). The handbrake stands between the seats, nothing else. The upper edges of windscreen and rear window are arcs, level at the centre line; the lid above keeps its slight peak.

## Interior

1. Dashboard as a deep shelf with a raised edge, like a chart table.
2. One round dial behind the wheel, one small screen beside it.
3. Gear lever high on the dashboard, flat floor between the seats.
4. Seats with one-piece backs, cloth with a single wave seam in body colour.
5. Door bins with rope-net texture; hooks for shopping bags.

## Recognition

Beyond 80 m by the tall square cabin on small wheels and the brow; at 40 m by the black wave; at night by wide squares with a bar below. Design target, not yet tested in the game.

## Originality

**May remind of:** A modern city hatchback or a retro-styled Japanese kei car.

1. Roof brow 7 cm in front of the glass.
2. Nose that leans forwards above and falls back below, instead of a rounded bubble.
3. Black waterline in a wave instead of straight plastic sills or wheel-arch trims.
4. Side windows without a step at the rear: the sill of the last window swells like the sheer line of a boat.

**Remaining risk.** Square lamps on a small upright car remind of several retro city cars. The body-coloured pillar and the brow must be kept in the model; without them the car is generic. Its size is 28 cm above the kei limit, so it must not be called a kei car.
