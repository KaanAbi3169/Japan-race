# Vehicle asset pipeline

Status: Tsurugane Yoiyami RS (hero) and Kobune Hiyori 1600 (first car of the shared generator), both version 0.1.0. NOT RUN IN STUDIO.

## Commands

```
<python with bpy> tools/blender/build.py <id> [--previews] [--samples 40]     # everything of one car, about 5 to 7 min, 15 previews about 15 min more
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
6. `details.py` and `cabin.py` add wheels, lamps, plates, mirrors, underbody and the right-hand-drive cabin from numbers of the design.
7. `car.py` sets materials, pivots, levels of detail and the merge rules for the runtime parts. LOD1 and LOD2 are generated with coarser
   settings, not decimated.

The hero was modelled by hand before this existed. Its shapes live in `yoiyami/` and are reached through `SPECIAL` in its design file. Its chunk
modules are byte for byte the ones from before the generator was shared.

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
| `OVERLAYS` | features glued onto the skin; nothing is cut out below them. Strips are split at door edges |
| `IN_LIDS` | features cut out of bonnet or boot lid, for example a scoop |
| `NOTCHES` | `{lid: [(lamp, distance)]}`: the lid runs around a lamp it would cross |
| `COWL` | black strip below the windscreen, half outline seen from above. It must **overlap** bonnet and screen; both win |
| `ROWS` | lines that become mesh edges, with offsets. For narrow creases across a lid |
| `FOLDS` | two lines, one below and one above each place where the skin turns quickly (shoulder, belt, roof edge, lid edges, bumper ledge) |
| `LODS` | mesh spacing per level. Flat cars take more, round ones less |
| `GROOVES`, `LAMP_DEPTH`, `PLATE_TEXT` | dark lines in a lamp, depth of the headlamp, two lines of invented text |
| `CABIN` | belt and floor height, dashboard shelf, instrument box, dials, steering wheel, seats, bench (leave out for two-seaters), tunnel, gear lever |
| `GAME_COLORS` | colours of this car in the game; `paint` is the first entry of `COLORS` |

2. **What the generator does with a feature** follows from its kind and name: `gap` = painted panel (`*_R` is mirrored to `*_L`, everything else crosses the
   centre line); `bumper_*` of kind `black_trim` = black bumper as its own part; other `black_trim` = opening with a dark back and a blade; `handle*` = pull flap
   on the nearest door; `light_front` = deep lamp with frame, bowl and two lenses; `light_rear` = block with the lamps drawn inside it cut out; `chrome` = raised mark;
   `glass` with a closed outline = side window, open from centre to centre = screen. A name drawn in two views is one part: closed outlines are united, open ones
   joined end to end, both starting at the centre line.
3. **Special shapes** (wing, scoop, other lamps): a small module with `extra(cutter, lod)` that returns `{part name: (material, pivot, mesh)}`; name it in
   the design as `EXTRA = "module"`. A part of the same name replaces the generated one, `None` removes it. No branches by car id in the shared files.
   `cutter` offers `flat`, `cut`, `at`, `lift` and the design as `cutter.d`. `extra` runs **after** the shared steps, so it cannot replace a step that
   fails: the car still needs body, bonnet, boot lid, screens and `CABIN` that the shared code can build. If it has none of them (Isoshigi: open cockpit,
   free front wheels), write a module with `build(lod)` like `yoiyami/car.py`, name it as `SPECIAL`, and call `Cutter`, `details.wheel`, `cabin.seat` and
   the others from there. `ARCH_FRONT = None` is understood by `Cutter`, `wheel_wells`, `underbody`, the hulls, `drawn_lift` and the validator.
4. **Order of work.** `--lod 1 --draft` until the picture agrees with the sheet and the list of counts fits (32 000 at most, 24 000 is the aim), then the full build,
   then the validator. After that add the id to `verify_modules.luau` and to the lists in `tests/world_runtime.spec.luau`, and a scenario to `tests/headless/smoke.luau`
   (`realMeshes(place, id)`). The game finds the car by its folder name, there is no other list.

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
* Not tried yet: open bumper lines (`bumper_*` of kind `gap` whose outline is a single shut line, as on Tomari, Markgraf, Falcetta and Saltpan) need closing points
  like `DOOR_TOPS`; the Isoshigi has no front wheel opening and no roof and needs `SPECIAL`. Wheels with arms and wheels that differ front and rear
  are built and tested as parts (`car.merged`, `MeshCodec`), but no finished car uses them.

## Wheels and openings

The physics lets a wheel travel to its bump stop. On the hero that is 90 mm and put the front tire 48 mm beyond the wheel opening. `designs/check.py: drawn_lift()`
measures per steering angle how far the tire may rise before it comes within 3 mm of the folded edge of the opening, or within 8 mm of the sheet where it fits behind that edge;
the build writes the table as `wheelRoom` into `init.luau` and `CarModel` draws no more than that. Physics, loads and sound are untouched. Hero, front: 40 to 42 mm. Hiyori, front: 82 mm straight ahead, 68 mm at full lock.

Known and left as it is: at full bump and lock the tires can touch the hidden liner of the wheel opening. `drawn_lift()` only looks at what is visible
from outside, the edge of the opening and the painted sheet.

## Parts and pivots

* LOD0 names are `door_R`, `door_R_card`, `wheel_FL_tire` and so on. A name prefix marks the assembly it moves with.
* Doors turn around a vertical axis at their front edge, the bonnet around its rear edge, the boot lid around its front
  edge, the steering wheel around `steering_axis` in the manifest. Wheels and calipers pivot at the hub.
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
| Tsurugane Yoiyami RS | 88 607 | 31 514 | 26 894 | 6 856 | 619 KiB |
| Kobune Hiyori 1600 | 74 556 | 24 838 | 21 550 | 7 004 | 476 KiB |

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
  so shut lines do not count. Wheel openings and the underside are left out. `KNOWN_GAPS` in a design excludes boxes; the hero has seven, one of them for
  a real flaw, a gap between rear window and boot lid through which the seats show.
* **Winding** (all levels): no triangle of a painted panel faces against its normals or its neighbour.
* **Penetration** (all levels): cabin, arch liners, engine and lamp housings stay inside the skin, 0.5 mm tolerance.
* **Small open loops** (all levels, modules): no hole under 120 mm across in a painted part, mirrors and handles
  included. The narrowest intended opening, an outlet in the rear bumper, measures 143 mm.

`--root DIR` checks another copy of the repository's outputs, for example an old commit unpacked with `git archive`.
The validator does not judge looks, texture stretching or intersections between two hidden parts. In LOD1 the black trim
is one part, so its deliberate overlaps with the paint are not measured.
