# Vehicle asset pipeline

Status: version 0.1.0 of the first car, work in progress. Not accepted by a reviewer. NOT RUN IN STUDIO.

## Commands

```
<python with bpy> tools/blender/build_setsuna.py [--previews] [--samples 40]   # about 4 min, previews about 12 min more
<python with bpy> tools/blender/build_setsuna.py --render LOD1_side LOD1_wheel  # only these previews, from the saved .blend
python3 tools/blender/validate_asset.py tsurugane_setsuna_rs                   # numpy only, exit code 1 on failure
luau tools/blender/verify_modules.luau                                         # decodes the modules with the game's MeshCodec
```

Pinned tool versions: `pip install bpy==5.3.1 numpy==2.5.5` (Pillow only for contact sheets). The manifest records the
versions a build used. The geometry uses no random numbers, but another numpy or Blender version may triangulate
differently. The `.blend` file differs in its bytes on every run, so it has no checksum in the manifest. It is written
for inspection only: edit the scripts, not the file.

## Outputs

| File | Content |
|---|---|
| `assets/source/<id>.blend` | one scene per level of detail |
| `assets/exported/<id>_LOD0.glb` | every part separate, engine bay included, 90 000 triangles at most |
| `assets/exported/<id>_LOD1.glb` | merged runtime parts, four wheels, 32 000 at most |
| `assets/exported/<id>_LOD2.glb` | distant car without a detailed cabin, 8 000 at most |
| `src/roblox/meshes/<id>/` | **LOD1** as Luau modules (`ARCHITECTURE.md` section 6), one wheel shared by all corners |
| `assets/manifests/<id>.json` | rights, counts, dimensions, pivots, steering axis, collision hulls, SHA-256 |
| `assets/previews/*.png` | Cycles renders of LOD0 and LOD1 |

LOD2 is not used by the loader yet. The loader draws the whole car at LOD1 at every distance.

## How the body is made

1. `setsuna_design.py` holds the styling curves. They define one implicit function F(x, y, z): a smooth intersection of
   side, top, nose and tail height fields, united with the greenhouse. The outer skin is F = 0.
2. `carkit/surface.py` projects between the skin and a flat, unrolled domain.
3. `exterior.py` draws shut lines on the skin. `carkit/mesh.py: panel()` cuts each panel out with a constrained
   triangulation, pulls it back by the gap and folds the edge inwards. Arches, windows and intakes are real openings.
   Character lines, the shoulder, the belt fillet and the sill kick get rows of mesh edges that end exactly on the shut
   line they cross. Triangles whose shading normal is still more than 6 degrees off the skin are split.
4. Normals come from the gradient of F, so highlights stay continuous across panels and at lower levels of detail.
5. `details.py` and `cabin.py` add wheels, lamps, aero, underbody, engine bay and the right-hand-drive cabin.
6. `car.py` sets materials, pivots, levels of detail and the merge table for the runtime parts. LOD1 and LOD2 are
   generated with coarser settings, not decimated.

Modelling frame: x right, y forward, z up. The export converts to the contract frame (x right, y up, -z forward).

## Parts and pivots

* LOD0 names are `door_R`, `door_R_card`, `wheel_FL_tire` and so on. A name prefix marks the assembly it moves with.
* Doors turn around a vertical axis at their front edge, the bonnet around its rear edge, the boot lid around its front
  edge, the steering wheel around `steering_axis` in the manifest. Wheels and calipers pivot at the hub.
* Runtime parts: seven painted panels stay separate so damage can bend them. Mirrors and handles belong to the doors.
  Glass, black trim, chrome and cabin are merged by material. Opening a door in the game therefore needs a different
  merge table, because door glass and door card would stay with the body.
* The reverse lamp uses the `plate` material: the runtime switches everything in `light_front` on with the headlights.
* The collision hulls in the manifest are not read by the game yet.

## Design rationale: Tsurugane Setsuna RS

Tsurugane began as a bell foundry. The Setsuna ("an instant") is a compact front-engine coupe with a long bonnet, a small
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
against the GLB, collision hulls, checksums and total binary size. Three checks compare the mesh with the styling
surface in `setsuna_design.py`, a fourth looks for holes:

* **Shading** (LOD0, LOD1, modules): at most 1 % of a painted panel's area may be shaded more than 8 degrees off the
  skin. The version of commit `d750e8e` had 4 to 11 % on most panels, visible as jagged highlights.
* **Winding** (all levels): no triangle of a painted panel faces against its normals or its neighbour.
* **Penetration** (all levels): cabin, arch liners, engine and lamp housings stay inside the skin, 0.5 mm tolerance.
* **Small open loops** (all levels, modules): no hole under 120 mm across in a painted part, mirrors and handles
  included. The narrowest intended opening, an outlet in the rear bumper, measures 143 mm.

`--root DIR` checks another copy of the repository's outputs, for example an old commit unpacked with `git archive`.
The validator does not judge looks, texture stretching or intersections between two hidden parts. In LOD1 the black trim
is one part, so its deliberate overlaps with the paint are not measured.
