# Ridgemark Saltpan 7.0

2016, muscle class, front engine, rear drive. Numbers: `tools/blender/designs/ridgemark_saltpan_70.py`. State: modelled, version 0.1.0, NOT RUN IN STUDIO.

![sheet](ridgemark_saltpan_70.webp)

## Character

A truck builder made a coupe out of what stood in the yard. The front leans into the wind with a high square bonnet, the sides are the walls of a load bed with a straight rail on top, and the roof is two boards: one level, one laid straight down to the tail. The tail is an upright tailgate that stands higher than the load rail. Heavy, plain and proud of it.

## Hard points

Metres, x right, y forward, z up. All agree with the catalogue within 1 cm.

| What | Value |
|---|---|
| Length, width, height | 4.82, 1.92, 1.40 (skin, without mirrors) |
| Wheelbase, track front / rear | 2.76, 1.60 / 1.62 |
| Nose, tail (y) | +2.310, -2.510; overhangs 0.930 and 1.130 |
| Tire radius, width front; rear | 0.345, 0.255; 0.345, 0.305 (**draw the rear 0.292 wide**) |
| Hubs, right side | (0.800, +1.380, 0.345), (0.810, -1.380, 0.345) |
| Wheel opening front | centre z 0.345, half width 0.42, height 0.415, squareness 3.4 |
| Wheel opening rear | centre z 0.345, half width 0.42, height 0.415, squareness 3.4 |
| Sill, ground clearance | 0.19, 0.14 |
| Windscreen foot, angle | (0, +0.690, 1.012), 38 deg from the horizontal |
| Highest point | z 1.400, level from y -0.3 to -0.8 |
| Rear roof plane | from (0, -0.900, 1.400), 9.2 deg from the horizontal, straight; meets the tail lip at z 1.14 |
| Driver, right-hand drive | x 0.39; hip (-0.34, 0.39), eye (-0.46, 1.095), pedals (0.6, 0.25), wheel hub (0.07, 0.8) as (y, z) |
| Pivots | `door_R` (0.885, 0.67, 0.6), `hood` (0, 0.735, 0.995), `trunk` (0, -1.87, 1.243), `bumper_front` (0, 2.05, 0.42), `bumper_rear` (0, -2.2, 0.4) |
| Mirror centre | (1.005, 0.52, 1.045) |
| Front wheel lift | 74 mm up to the stop, rear 73 mm |

**Rear tire.** The mesh is drawn 0.292 m wide, physics keeps 0.305 m. The wider tire would end 2 mm inside half the body width, which is too close for a wheel arch. The difference is only in the picture; do not change the catalogue.

## Sections

Half width of the skin at height z, and its top on the centre line. The rounded nose and tail explain small values at the ends.

| y | top | z 0.3 | z 0.5 | z 0.7 | z 0.9 | z 1.1 | z 1.3 |
|---|---|---|---|---|---|---|---|
| +2.19 | 0.975 | 0.438 | 0.850 | 0.901 | 0.913 | - | - |
| +1.90 | 0.992 | 0.924 | 0.930 | 0.926 | 0.936 | - | - |
| +1.38 | 1.006 | 0.953 | 0.960 | 0.956 | 0.944 | - | - |
| +0.79 | 1.017 | 0.934 | 0.928 | 0.924 | 0.942 | - | - |
| +0.00 | 1.394 | 0.933 | 0.927 | 0.923 | 0.939 | 0.774 | 0.645 |
| -0.79 | 1.400 | 0.934 | 0.929 | 0.925 | 0.939 | 0.759 | 0.630 |
| -1.38 | 1.322 | 0.953 | 0.960 | 0.956 | 0.937 | 0.709 | 0.580 |
| -1.99 | 1.223 | 0.924 | 0.930 | 0.926 | 0.927 | 0.632 | - |
| -2.39 | 1.159 | 0.554 | 0.915 | 0.914 | 0.914 | 0.708 | - |

## Panels

* Two doors, 1.39 m long, upright shut lines. The pressed field runs across door and body: its edges must meet.
* Bonnet over almost the full width with two raised ridges, x 0.28 to 0.44. Hinge at the rear edge.
* Boot lid from the rear window to the tail, `trunk` includes the framed tailgate panel. Rear window lies flush in the straight roof plane. The lip runs over the full width at z 1.14.

## Lamps and fittings

**Binding for the modeller** are the outlines in the `.py` file: `FEATURES` holds every lamp, window, shut line and trim as points on the skin, `WHEEL` the arm widths as shares of the rim radius. Lamp centres, right side (x, z): front (0.780, 0.773) in a box around (0.780, 0.750), rear (0.785, 0.828).

* Front: shadow gap 1.24 x 0.18 m, 6 cm deep, with one thin bar and **no lamp in it**. Outside it, 110 mm away, each lamp has its own upright metal box of 100 x 220 mm, 20 mm proud of the front, held by four visible bolts. White lens 72 x 122 mm above, amber 72 x 35 mm below.
* Below: plain bumper face with a slot and two square tow openings.
* Rear: upright blocks 100 x 275 mm, z 0.690 to 0.965, beside the framed panel: red, amber, white from top to bottom.
* Mirrors: large, upright, black arm. Handles: long black bars under the rail. Two stake pockets per side in the rail. Exhaust: one 92 mm pipe per side, below the black skirt.

**Wheel.** Five short thick arms, 6 visible nuts, bright rim edge. Rim 459 mm, tall tire wall.

**Colours.** Dry Lake Ochre `#B9772E`, Barn Blue `#2E4A66`, Primer Black `#25272A`. The first is the default.

**Plate.** `REDLINE 330 / SP 70-16`, 330 x 165 mm, invented series.

## Changed while modelling

The numbers in the `.py` file are the current ones. Changed against the first sheet:

* Exhaust 22 mm higher (z 0.342) and the black skirt raised to z 0.398: the pipes went through the painted bumper. The rear plate moved up 23 mm with it.
* Fuel filler: a flap behind the rear wheel (y -1.69 to -1.805, z 0.784 to 0.860). On the rail above the wheel it lay across the edge of the wheel opening.
* The framed field of the tailgate is pressed in by 10 mm and belongs to the skin. It is part of `trunk`.
* The swelling around the wheel openings runs out over 75 mm instead of 55, else its highlight was jagged.
* Upper corners of the windscreen rounder; screens and lid level on the centre line, no peak.
* The thin bar in the front gap is chrome, the tow openings are dark openings with a hook.
* Rear bench for two, which the sheet did not mention.

## Interior

1. Upright, flat dashboard with bolted panels and one long grab bar.
2. Three square dials in a row, engine speed in the middle.
3. Thick three-spoke wheel, short lever on a high tunnel.
4. Broad flat seats with ribbed fabric.
5. Everything can be worked with gloves: large knobs, no touch screen.

## Recognition

Beyond 80 m by the long level bonnet, high waist and the roof of two straight lines; at 40 m by the square wheel openings; at night by two uprights far apart. Design target, not yet tested in the game.

## Originality

**May remind of:** An American fastback coupe of the late 1960s or its modern revival.

1. No hip: the rail is straight from lamp to lamp. Every real car of this kind swells over the rear wheel.
2. Square wheel openings, stake pockets and a tailgate, all from a pickup.
3. Lamps outside the dark gap in bolted boxes, like work lamps on a truck; nothing shines inside the gap.
4. Level roof, then one straight plane without any curve, ending on an upright tailgate.
5. Closed rear pillar without window, louvre or scoop; one upright lamp per side instead of round pairs or bars.

**Remaining risk.** Medium. A long roof slope on a two-door car always reminds of this kind of coupe. Keep the lamps out of the gap, the slope straight, the pillar closed and the sides flat.
