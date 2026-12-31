# Vehicle asset pipeline

Status: Tsurugane Yoiyami RS (hero) and six cars of the shared generator, Kobune Hiyori 1600, Kobune Tomari 1.2, Kaltenrode Markgraf V8, Ridgemark Saltpan 7.0, Veltrani Falcetta and Shiranami Isoshigi, all version 0.1.0. NOT RUN IN STUDIO.

## Commands

```
<python with bpy> tools/blender/build.py <id> [--previews] [--samples 40]     # everything of one car, about 3 to 5 min, 15 previews about 15 min more
<python with bpy> tools/blender/build.py <id> --lod 1 --draft DIR --views front34 cockpit   # while working: one level, triangle list, small pictures, writes nothing else
<python with bpy> tools/blender/build.py <id> --render LOD1_side LOD1_wheel    # only these previews, from the saved .blend
python3 tools/blender/validate_asset.py <id>                                   # numpy only, about 1 min, exit code 1 on failure
luau tools/blender/verify_modules.luau                                         # decodes the modules of all cars with the game's MeshCodec
```

Pinned tool versions: `pip install bpy==5.3.1 numpy==2.5.5` (Pillow only for contact sheets). The manifest records the
versions a build used. The geometry uses no random numbers, but another numpy or Blender version may triangulate
differently. The `.blend` file is not in git: the scripts are the source. The build writes it to `build/blend/<id>.blend`
for inspection and for `--render`; it differs in its bytes on every run.

## Outputs

| File | Content |
|---|---|
| `build/blend/<id>.blend` | one scene per level of detail, not in git |
| `assets/exported/<id>_LOD0.glb` | every part separate, engine bay included, 90 000 triangles at most |
| `assets/exported/<id>_LOD1.glb` | merged runtime parts, four wheels, 32 000 at most |
| `assets/exported/<id>_LOD2.glb` | distant car without a detailed cabin, 8 000 at most |
| `src/roblox/meshes/<id>/` | **LOD1** as Luau modules (`ARCHITECTURE.md` section 6), one wheel shared by all corners, or one per axle if the tires differ |
| `assets/manifests/<id>.json` | rights, counts, dimensions, pivots, steering axis, collision hulls, SHA-256 |
| `assets/previews/*.webp` | Cycles renders of LOD0 and LOD1, 1280 px wide, quality 85 |

LOD2 is not used by the loader yet. The loader draws the whole car at LOD1 at every distance.

## How the body is made

1. `designs/<id>.py` holds the styling curves. They define one implicit function F(x, y, z). The outer skin is F = 0.
2. `carkit/surface.py` projects between the skin and a flat, unrolled domain.
3. `exterior.py` lifts the outlines of the design onto the skin and cuts the parts as polygon booleans in that domain: a door is its line
   minus the window, the body is what nobody else takes. `carkit/mesh.py: panel()` triangulates each part, pulls it back by the gap and
   folds the edge inwards, so shut lines, wheel openings and lamps are real openings.
4. Folds get rows of mesh edges, one per 8 degrees (LOD0) or 18 degrees (LOD1) of turning. Triangles whose shading normal is still
   further off the skin, or that lie more than 4.5 mm (LOD0: 3 mm) from it, are split.
5. Normals come from the gradient of F, so highlights stay continuous across panels and at lower levels of detail.
6. `details.py` and `cabin.py` add wheels, lamps, plates, mirrors, underbody and the right-hand-drive cabin from numbers of the design. `cabin_styles.py`
   holds the dashboards, seats and door cards with a character of their own.
7. `car.py` sets materials, pivots, levels of detail and the merge rules for the runtime parts. LOD1 and LOD2 are generated with coarser
   settings, not decimated.

The hero was modelled by hand before this existed. Its shapes live in `yoiyami/` and are reached through `SPECIAL` in its design file. Flanks, covers
and numbers of the liners come from the shared modules, through `CAR` in `yoiyami/exterior.py`.

Modelling frame: x right, y forward, z up. The export converts to the contract frame (x right, y up, -z forward).

## Adding a car

Read this section, the design sheet of the car and `designs/kobune_hiyori_1600.py`; the other scripts only if a shape is missing.

1. **Design file.** `designs/<id>.py` already has the curves, `SKIN`, `FEATURES`, `WHEEL`, `MIRROR`, `EXHAUST`, `DRIVER`, `PIVOTS`. The outlines are binding.
   Use `designs.kit.Skin`. Append a block "modelling data" like the one of the Hiyori:

| Name | Meaning |
|---|---|
| `SEAL`, `FRIT` | width of the rubber around side windows and of the printed border of the screens |
| `DOOR_TOPS` | points that close each door line, which stops at the belt, around its window. Order: go on from the last point of the line |
| `DOOR_LINES` | only if a door line of `FEATURES` leaves less than 15 mm of metal beside a wheel opening: the line to use instead, ending inside the opening |
| `LINES` | lines from several views in one piece: `{name: [(view, points), ...]}`. For `bumper_*` of kind `gap` the upper shut line, from **inside** the wheel opening to the centre line; everything below it is the bumper. It may run on below a lid or into a lamp, whose edge is the seam there. For a lid it replaces the outlines of `FEATURES` |
| `OUTLINES` | `{(name, view): points}`: an outline to use instead of the one in `FEATURES`, for the same reasons as `DOOR_LINES` |
| `HATCHES`, `ROOF_PANEL` | tail door with a screen in it, and the middle of the roof (y, half width, y) cut in the plan view. A car whose roof reaches behind `SKIN.rear` needs the second |
| `BASE_SKIN`, `VISOR` | a roof edge that stands forward: the skin without it, and the numbers for `EXTRA = "visor"` |
| `OVERLAYS` | features glued onto the skin; nothing is cut out below them. Strips are split at door edges |
| `IN_LIDS` | features cut out of bonnet or boot lid, for example a scoop |
| `NOTCHES` | `{lid: [(lamp, distance)]}`: the lid runs around a lamp it would cross |
| `COWL` | black strip below the windscreen, half outline seen from above. It must **overlap** bonnet and screen; both win |
| `ROWS` | lines that become mesh edges, with offsets. For narrow creases across a lid |
| `FOLDS` | two lines, one below and one above each place where the skin turns quickly (shoulder, belt, roof edge, lid edges, bumper ledge) |
| `ARCH_ROWS` | more rings of mesh edges around the wheel openings, metres from the edge. Where a wide flare begins, highlights get jagged without them |
| `LODS` | mesh spacing per level. Flat cars take more, round ones less |
| `GROOVES`, `LAMP_DEPTH`, `PLATE_TEXT` | dark lines in a lamp, depth of the headlamp, two lines of invented text |
| `LAMP_STYLES`, `LAMP_MARGIN`, `COVERED`, `SLOTS` | another make of a lamp (`lantern`, `recessed`, `tail_lamp`); how close a small lamp may come to the edge of the big one before the strip between them is dropped; clear pane over a dark opening; blades and depth of an opening |
| `CABIN` | belt and floor height, dashboard shelf, instrument box, dials, steering wheel, seats, bench (leave out for two-seaters), tunnel, gear lever. `dash`, `seats`, `cards` choose from `cabin_styles.py`, `rear_seats` replaces the bench by two seats. Without a bench `back` is the y where floor and tunnel end, `visors` the place and width of the sun visors; `wheel.flat` cuts the steering wheel below the hub |
| `LINED` | y where the lining of the roof ends at the tail; without it the lining stops behind the seats |
| `BLACK_DEPTH` | how deep the hole check lets a black opening be, 0.035 m without it. Only for a depth the sheet asks for (Saltpan: front gap 6 cm) |
| `DEPTHS` | `{name: depth}`: openings of `FEATURES` whose black trim and dark metal lie deeper than 35 mm (hero: intakes and slit, 11 to 13 cm) |
| `FRIT_UNDER` | how far the printed border goes on below the sheet at LOD1, none without it. Where the coarse border cuts the corner of the opening (Saltpan 12 mm). `FRIT_INSIDE`: the same for its side towards the cabin, all levels (Markgraf 15 mm) |
| `PIPES_BELOW` | pipes and silencer below the car, LOD0 only, if the shared pipe would miss the tails: `([(points, radius), ...], (size, middle))` |
| `BLINDS` | black sheets 16 mm behind the skin that face into the car, LOD0 and LOD1: `(view, (from, to), (from, to)[, m below the skin])`. For panels seen from behind through a grille, a lamp or the windows on the other side |
| `EDGE_ROOM` | room between the drawn tire and the edge of its opening at full bump, 0.003 m without it. More where the sheet leans and its fold hangs into the opening (Falcetta, wing crests) |
| `TRAY`, `STRUTS` | half width of the covers beside the front wheels; how far foot and head of the suspension struts stand inside the hub. For cars whose wheels touch them at full lock |
| `LINER_FOOT` | lower edge of the inner wall of a wheel well, 0.25 m without it. For a car without a frame beside the wheel the floor cover, else one sees up into the body |
| `SURFACES` | skins a painted triangle may lie on, for the shading and distance checks. For a car whose fin, hoop or wing stands on sheet that goes on below them: `(SKIN, BASE_SKIN)` |
| `OPEN`, `SMALL_OPENINGS` | open car: closed hull, rim of the cockpit seen from above, lowest and highest point of its contents, names of the parts that may be seen in it, depth. Lamps that are smaller than the smallest accepted hole |
| `GAME_COLORS` | colours of this car in the game; `paint` is the first entry of `COLORS` |

2. **What the generator does with a feature** follows from its kind and name: `gap` = painted panel (`*_R` is mirrored to `*_L`, everything else crosses the
   centre line); `bumper_*` of kind `black_trim` = black bumper as its own part; other `black_trim` = opening with a dark back and a blade; `handle*` = pull flap
   on the nearest door; `light_front` = deep lamp with frame, bowl and two lenses; `light_rear` = block with the lamps drawn inside it cut out; `chrome` = raised mark;
   `glass` with a closed outline = side window, open from centre to centre = screen. A name drawn in two views is one part: closed outlines are united, open ones
   joined end to end, both starting at the centre line. `paint` with `handle*` = flush handle, a panel of its own in the door; `chrome` drawn from the centre line = bar across an opening. `flap` = cut out of the body, the lid comes from `EXTRA`.
3. **Special shapes** (wing, scoop, other lamps): a small module with `extra(cutter, lod)` that returns `{part name: (material, pivot, mesh)}`; name it in
   the design as `EXTRA = "module"`. A part of the same name replaces the generated one, `None` removes it. No branches by car id in the shared files.
   `cutter` offers `flat`, `cut`, `at`, `lift` and the design as `cutter.d`. `extra` runs **after** the shared steps, so it cannot replace a step that
   fails: the car still needs body, bonnet, boot lid, screens and `CABIN` that the shared code can build. If it has none of them (`isoshigi.py`: open cockpit,
   free front wheels), write a module with `build(lod)` like that one, name it as `SPECIAL`, and call `Cutter`, `details.wheel`, `cabin.seat` and
   the others from there. `ARCH_FRONT = None` is understood by `Cutter`, `wheel_wells`, `underbody`, the hulls, `drawn_lift` and the validator.
4. **Order of work.** `--lod 1 --draft` until the picture agrees with the sheet and the list of counts fits (32 000 at most, 24 000 is the aim), then the full build,
   then the validator. After that add the id to `verify_modules.luau`, to the lists in `tests/world_runtime.spec.luau` and to the list of cars in `tests/headless/smoke.luau`
   (above `realMeshes(place, entry[2])`). The game finds the car by its folder name, there is no other list.

**Traps**

* **Hole in the pillar.** The points in `DOOR_TOPS` are drawn from the side, the windscreen from the front. Where both run up the front pillar they can
  meet without that being visible in either view; then the painted strip between them is missing and the lining shows. The build stops when a door line
  comes closer than 15 mm to a screen, and the validator looks for holes from outside.
* Pillars need folds as well, or their outline looks scalloped: two lines up the corner and a fifth entry `"up"` in `FOLDS`.
* `COWL` has to reach 15 mm under the border of the windscreen along its whole foot, which curves back towards the pillar, and its front edge has to
  cover the rear corners of the bonnet.
* `NOTCHES`: if the lamp ends close to the edge of the lid, give a third number, so the seam crosses that edge at a right angle.
* `outline ... leaves the skin`: a point of `FEATURES` misses the body in that view, mostly beyond a rounded corner.
* A line in `FOLDS` runs along the car or around its corners, never across the roof: the unrolled plane has a cut there. End it before it meets the corner of a lamp.
* `WARNING ...: triangle folded over`: must not appear; the validator fails on it. `panel(unfold=True)` already merges border points closer than 3 mm, cuts spikes and
  joins slivers. What is left is mostly a strip of metal or glass thinner than about 5 mm between two outlines (then let one outline reach the other, as
  `DOOR_LINES` and `tail_lamp` do) or a fold that ends inside a corner (shorten the line).
* `shading is more than 8 degrees off`: a fold is missing in `FOLDS`. Smaller mesh spacing costs far more triangles than one more fold.
* No part may exceed 20 000 triangles; at LOD0 that is the `body`.
* A line drawn in two views may leave open how it gets around the edge of the car. A straight joint there is lifted differently by the two sheets and the gap opens to
  2 cm; the pieces of `LINES` are joined along the skin instead.
* Black bands, doors and vents that end within about 10 mm of a wheel opening leave a splinter: let them run into the opening (`OUTLINES`, `DOOR_LINES`) or glue them on.
* The upper outer corner of `COWL` ends **inside** the lower corner of the windscreen. If it ends beside it, a tab of paint stays between strip and glass.
* One pair in `FOLDS` over two folds that fade at different speed (shoulder and foot of the window behind the doors) makes the rows drift across the highlight: a zigzag.
  Give each its own pair.
* `body: triangle folded over` in the middle of the roof: the cut of the unrolled plane at `SKIN.rear` lies in open sheet. Move it below a screen or use `ROOF_PANEL`.
* A sharp projecting edge (brow, lip) in the skin tears the sheet behind it, the rays see only its outside: `BASE_SKIN` and a part of its own.
* Crest and valley of a shoulder that lie 2 to 4 cm apart are two folds, not one: with one pair the rows of LOD1 cross from one to the other and the highlight ripples.
* A dark X or a light spot in the middle of a flat lid: one normal on the centre line is off. A row in `ROWS` through that place cures it.
* The upper edge of a screen needs a horizontal tangent at the centre line, else both halves meet in a peak. Points of an arc in `FEATURES` do it; the direction into the
  corner should stay as it was, a sharper corner opened a gap beside the border of the glass at LOD1.
* The back of an opening goes on 22 mm behind the edge (`SLOT_REACH`), else light shows below it from above.
* Floor, bulkhead and side trim end at the liners of the wheels (`liner_wall`, `liner_top` in `details.py`). The liners have a second sheet towards the cabin, 2 mm apart:
  with both on the same place `Mesh.clean` takes them for one sheet folded over and removes them.
* The same trap for the covers below nose and tail (`trays`): both sheets stood on one place, so all of them were missing. They are 2 mm apart now. Every
  sheet that needs a second side is moved by `.offset(0.002)`.
* The cabin is closed by single sheets that only exist towards the eye: `flank` (side of the foot well, posts behind the door edges), `rear_wall`, `parcel_shelf`,
  sills and wings of the bulkhead in `cabin.shell`. They end `EDGE` (8 mm) inside the skin. Numbers come from the skin and `CABIN`, nothing to set per car.
  A shelf or trim over a place where the shoulder drops (Hiyori, y -1.18 to -1.36) needs a row every 3 to 4 cm, else it cuts through the sheet.
* **Rubber and printed borders** have a second sheet towards the cabin (`INNER`), 11 and 6 mm behind the outer one. It overlaps the edges by 4 mm: the coarse outlines
  of both do not agree better than that at LOD1. Its mesh is twice as coarse; it costs about 150 to 280 triangles per car at LOD1 and 340 to 570 at LOD0.
* A wheel at full droop reaches further out at the height of the sill than at rest. The lower corners of an opening have to stand 32 cm from the middle of a 316 mm tire (`ARCH_FOOT`).
* Faces of small parts that stand on something are never seen: `shown` in `yoiyami/details.py` drops them, about 400 triangles at LOD1.
* A liner is widest at the height of the wheel's middle and draws back below. Floors and sills reach under it by `liner_foot`.
* The lining keeps every triangle that reaches above belt and shelf. The old rule (lowest corner within 5 cm of the belt) left teeth with daylight between
  them, and any new row in `ROWS` or `FOLDS` moved the teeth.
* **Steep hollows** (inner side of the Falcetta's wing crests): the rays that find the skin pass over the hollow and the shading tears. `SKIN.TILT` sets how steep they are.
* **Steps in the skin** (lamp boxes of the Saltpan): keep them out of `BASE_SKIN` and build them in `EXTRA`, or the sheet tears at each step.
* Meshes that `EXTRA` returns after `.both()` must not be mirrored again: every triangle is there twice then, and `Mesh.clean` deletes both.
* A car lower than 12 cm at the sill: the wheel opening goes through the lower edge by itself. It once left a strip of paint across each wheel.
* **Mid engine** (`falcetta.py`): bulkhead with a window, tub and engine are parts of `EXTRA`; the engine stands where `data/vehicles` puts it, there is no bench. The bay
  has walls of its own, else one looks through the pane into the wheel liners.
* A flat accent on a door card sinks into the coarse card of LOD1. `cabin_styles.card_plate` follows the card and stands clear of it.
* **Open car** (`isoshigi.py`): cut the panels out of the **closed** hull (`BASE_SKIN`), then add the tub. Put the cuts of the unrolled plane where a lid or another part
  covers them. Everything is seen from both sides: wheels need the back of rim and disc (`inner_side`), tubes without lids a check which side is outside (`solid`), the deck
  ahead of the rim a sheet below it, and the floor cover has to lie within 4 mm of the lower edge, else its fold shows from behind.
* **Parts that turn with a wheel but do not spin** are called `caliper_<corner>_...`; the game needs nothing else. They count as wheel parts and get no dents.
* **Arms of a free wheel** do not move with it. An upright curved around the steering axis (`UPRIGHT`) and taller than the travel keeps them connected. A rod that meets the
  tub at a flat angle may never get inside: `rod_root` stops the build then.
* Between the fold of a wheel opening and its liner stays a slot of 24 mm (`LINER`), through which one sees the flank from behind. `arch_lip` closes it here; on the other cars it was not measured.
* A tail that draws in below: the wheel opening runs out of the side into the rear face, so every point of its lower edge is put on the skin (`Outlines.wheel`).

## Wheels and openings

The physics lets a wheel travel to its bump stop. On the hero that is 90 mm and put the front tire 48 mm beyond the wheel opening. `designs/check.py: drawn_lift()`
measures per steering angle how far the tire may rise before it comes within 3 mm of the folded edge of the opening, or within 8 mm of the sheet where it fits behind that edge;
the build writes the table as `wheelRoom` into `init.luau` and `CarModel` draws no more than that. Physics, loads and sound are untouched. Hero, front: 40 to 42 mm. Hiyori, front: 82 mm straight ahead, 68 mm at full lock. Tomari, front: 67 and 62 mm. Markgraf, front: 48 to 50 mm. Saltpan, front: 73 mm. Falcetta, front: 51 to 52 mm, rear 38 mm. Isoshigi, rear: 41 mm; the front wheels have no opening and no limit.

The inner wall of a front liner leaves room for 40 degrees of lock, the largest in the catalogue. Measured on LOD0 over all rows of `wheelRoom`, both ends of
the lift: the tires of the Tomari touch nothing (at LOD1, with its coarser liner, the rear ones graze the liner at full bump). Those of the Markgraf touch only the hidden suspension struts (`chassis_metal`, LOD0 only) at full lock.
Saltpan and Falcetta touch nothing, at both levels, at rest, over the whole lock, at full bump and at full droop. Smallest gaps: Saltpan 4 mm (wheel opening at full bump) and 10 mm (struts,
lock and droop); Falcetta 3 mm (front opening at full bump) and 7 mm (lower corner of the rear bumper at full droop).
Hero, LOD0 and LOD1: the tires touch nothing at rest, over the whole lock up to the 42.5 degrees of the inner wheel, at the drawn bump and hanging down by 100 mm.
Those of the Hiyori touch the top of the liners at full bump, front and rear, and there the foot of the rear side trim. `drawn_lift()` only looks at what is
visible from outside, the edge of the opening and the painted sheet.

Isoshigi, LOD0 and LOD1, front wheels with wing and stays from 40 degrees left to 40 degrees right in steps of 5, at 56 mm droop, at rest, 20 and 64 mm up, rear wheels at 52 mm
droop, at rest and 41 mm up: nothing touches but the arms and the upright they end in. Smallest gaps, LOD1 and LOD0: rear tire to the fold of its opening 5.7 and 6.2 mm (41 mm up), to the
lower corner of the rear bumper 8.6 and 6.9 mm (full droop), to the strip behind the fold 6.6 and 7.3 mm; stays to arms 7.3 and 7.0 mm; stays to front tire 7.0 mm, stays to rim 7.4 to 8.1 mm; front rim to arms 10.7 and 11.3 mm, front tire to arms 16.0 and 11.1 mm;
upright to caliper 8.9 mm, to the rim 21.5 and 18.9 mm.

## Parts and pivots

* LOD0 names are `door_R`, `door_R_card`, `wheel_FL_tire` and so on. A name prefix marks the assembly it moves with.
* Doors turn around a vertical axis at their front edge, the bonnet around its rear edge, the boot lid around its front
  edge, the steering wheel around `steering_axis` in the manifest. Wheels and calipers pivot at the hub.
* Cockpit (`tools/blender/cockpit.py`): needles (`cockpit_rpm`, `_speed`, `_boost`, `_coolant`, pivot on the dial axis), pedals (`cockpit_throttle`,
  `_brake`, `_clutch`, pivot at the hinge; the Yoiyami has a `_arm` part each in a second material) and `steering_wheel*` (hub) are runtime parts of
  their own, listed in the `cockpit` table (ARCHITECTURE.md section 6). The eye point is `driver.eye`, the column `steering_axis`, the pivots are the
  `pivot` of each part in the mesh module. Scales are in `DIALS`: the first red mark is the red line, the overheating temperature or the largest
  boost of the catalogue; long marks every 1000 rpm, every 100 km/h (Falcetta 120, its speedometer is small). Kaltenrode (two screens) and Isoshigi
  (one display) have no needles. The gear lever does not move yet.
* Runtime parts: painted panels and bumpers stay separate so damage can bend them (the dents work on every part of the body, whatever its
  name). Painted mirrors and handles belong to the doors.
  Glass, black trim, chrome and cabin are merged by material. Opening a door in the game therefore needs a different
  merge table, because door glass and door card would stay with the body.
* The reverse lamp uses the `plate` material: the runtime switches everything in `light_front` on with the headlights.
* `colors` for `light_front` and `light_rear` do not last: `Materials.apply` sets the colour of the lamps again whenever they are switched.
* The collision hulls in the manifest are not read by the game yet.

## Measured

| Car | LOD0 | LOD1 drawn | LOD1 stored | LOD2 | Modules |
|---|---|---|---|---|---|
| Tsurugane Yoiyami RS | 88 675 | 31 954 | 27 334 | 7 162 | 626 KiB |
| Kobune Hiyori 1600 | 79 448 | 27 136 | 23 848 | 7 160 | 524 KiB |
| Kobune Tomari 1.2 | 75 488 | 23 584 | 20 536 | 6 442 | 482 KiB |
| Kaltenrode Markgraf V8 | 79 101 | 26 157 | 23 681 | 7 820 | 571 KiB |
| Ridgemark Saltpan 7.0 | 85 904 | 30 526 | 28 326 | 7 088 | 637 KiB |
| Veltrani Falcetta | 78 640 | 27 437 | 25 441 | 7 145 | 596 KiB |
| Shiranami Isoshigi | 70 204 | 25 391 | 23 011 | 6 843 | 554 KiB |

The validator allows 25 MB in `assets/` for one car and 60 MB for all.

## Design rationale: Tsurugane Yoiyami RS

Tsurugane began as a bell foundry. The Yoiyami ("dusk") is a compact front-engine coupe with a long bonnet, a small
cabin set back on wide shoulders, and wheels that fill the arches. Its own signs are:

* **Two-stroke shoulder.** One line starts at the headlight and fades out in the door. A second starts lower in the door
  and rises over the rear wheel. They overlap instead of forming one continuous waistline.
* **Bell-curve tail lamps.** One slim lit line per side climbs from the inside, crests before the corner and drops down
  the flank. The panel between the lamps is unlit. Indicator and reverse lamp follow the same curve below it.
* **Slashed window edge.** The rear quarter window ends in a forward-leaning cut, followed by three parallel gills.
* **Blade headlights.** One light blade above three small recessed projectors, linked to a narrow slit in the nose.
* **Bell emblem** on the nose: crown knob, domed body, flared mouth with a separate lip band, clapper. The plates carry fictional text.

No real vehicle was used as a template or traced. Resemblance to existing cars is judged by eye only, so an independent
review is needed before release.

## What the validator checks

Size against `src/vehicles/catalog/<id>.luau`, hub positions, tire size, triangle and vertex limits, degenerate and
doubled triangles, NaN, normal length and facing, UV range, hinge pivots, chunk size, base64 round trip, module bounds
against the GLB, collision hulls, checksums and total binary size. The body, the doors and lids the design asks for
have to exist and to be painted. These checks compare the mesh with the styling surface of the design file:

* **Shading** (LOD0, LOD1, modules): at most 1 % of a painted panel's area may be shaded more than 8 degrees off the
  skin. The version of commit `d750e8e` had 4 to 11 % on most panels, visible as jagged highlights.
* **Distance** (all levels): a painted triangle whose corners lie on the skin stays within 5 mm of it (LOD0), 6 mm (LOD1), 65 mm (LOD2). More is a
  scalloped outline. A design can set its own `SAG`; the hero needs 10.5 mm at LOD1.
* **Holes** (all levels, both sides, `skin_rays.py`): the car is looked at from ten directions with a ray every 3 mm. Fails where the first hit lies too
  deep below the skin: cabin 12 mm, paint and black trim 8 to 10 mm (35 mm inside lamps and black openings), over a patch of about 12 x 15 mm or more,
  so shut lines do not count. Wheel openings and the underside are left out, wheels and calipers may be seen through anything (by part name, not by material). `DEPTHS` allows more in a named opening.
* **Winding** (all levels): no triangle of a painted panel faces against its normals or its neighbour.
* **Penetration** (all levels): cabin, arch liners, engine and lamp housings stay inside the skin, 0.5 mm tolerance.
* **Contact** (all levels and the modules): no part of the cabin stands in a tire at rest, no tail pipe of `EXHAUST` goes through a bumper or painted sheet.
* **From outside** (LOD0 and the modules, `skin_rays.from_outside`): 30 eyes of players around the car, 1.1, 1.6 and 2.2 m high, back faces culled as in the game, rays every 3 mm.
  Fails where the first sheet is turned away and the road (more than 40 rays, 3.6 cm2) or another part (110 rays, 10 cm2) shows instead, per part and picture. What lies below that
  is printed as `NOTE`. Left out: dark parts instead of dark ones, and the cabin side of the rubber behind its own pane. **Holes** does not cull and cannot see this kind of fault.
  Before dropping "hidden" faces (`shown`), run it: the floor below the front intakes of the Yoiyami went missing that way.
* **From below** (all levels and the modules, `skin_rays.from_below`): rays every 3 mm, straight up and leaning 27 degrees to four sides, back faces culled. Each one that
  crosses the lower edge of the body inside its outline has to meet a surface at most 16 cm above that edge. Left out are the outer 20 mm, the wheel openings and slits up to 6 mm.
* **From inside** (LOD0 and the modules, `skin_rays.from_inside`): six pictures around the driver's eye, the cockpit camera of the game (`CameraRig.luau`, closed cars) and an eye on the rear seat, one ray every 0.29 degrees or less.
  A ray that ends in nothing or on a wheel must have gone through a window, and not through the back of rubber or printed border, window or not.
  Tolerance: slits seen less than 0.7 degrees wide, and 8 rays per eye in all.
* `KNOWN_GAPS`, `KNOWN_BELOW`, `KNOWN_INSIDE`, `KNOWN_WELLS` and `KNOWN_CONTACTS` in a design name accepted places as box and greatest number of rays. No car has any.
* **Cockpit** (`cockpit_check.py`, decoded modules): dial pivots and marks, needles visible past the wheel, pedals clear of floor and bulkhead, wheel free of contact at every angle.
* **Foot wells** (LOD0 and the modules, `skin_rays.foot_wells`): ten pictures from the driver's eye at the plane of the pedals, door to door, rays 0.75 mm apart, so a slit 3 mm wide
  counts. Tolerance: 40 of these rays in all.
* **Open cars** (`OPEN` in the design): inside the rim, and only there, one may see the parts named, to the depth given; nothing at all behind the opening is a hole as before. From the eye
  a ray may leave over the rim, not through the body. In addition no sheet may be seen from behind (`skin_rays.turned`, LOD0 and the modules): 20 directions from the
  side and above, five from below, one eye. A sheet turned away must have its other face within 35 mm behind it. Glass is left out, tolerance 16 rays (1.5 cm2) in all views.
* **Shells inside out** (all levels, modules, all cars): a closed shell whose signed volume is negative. Shells with more than 3 % open edges are left out, so a tube without lids is not judged.
* **Arms of open wheels** (`RODS`): every point of an inner end lies at least 6 mm below the skin of the tub (all levels); at LOD0, LOD1 and in the modules each outer end cuts the
  upright at rest, at both locks and at both ends of the travel (`FRONT_TRAVEL`).
* **Small open loops** (all levels, modules): no hole under 120 mm across in a painted part, mirrors and handles
  included. The narrowest intended opening, an outlet in the rear bumper, measures 143 mm.

`--root DIR` checks another copy of the repository's outputs, for example an old commit unpacked with `git archive`.
The validator does not judge looks, texture stretching or intersections between two hidden parts. In LOD1 the black trim
is one part, so its deliberate overlaps with the paint are not measured.
