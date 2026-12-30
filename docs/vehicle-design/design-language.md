# Design language of the makers

Binding for every body. Data: `src/vehicles/Manufacturers.luau`. Numbers per car: `tools/blender/designs/<id>.py`, sheets: `cars/<id>.md`.
**The `.py` file is binding** for lamp centres, window outlines, shut lines and wheel arm widths; the sheet explains, the picture is drawn from the file.
State: drawn and checked by numbers. No body except the Yoiyami RS is modelled. NOT RUN IN STUDIO.

![all seven cars](cars/lineup.webp)

## One idea per maker

A maker is recognised by one picture that shapes the whole car. If a detail does not come from the picture, leave it out.

| Maker | Picture | Proportion | Surface | Habit |
|---|---|---|---|---|
| Kobune | a harbour boat | upright cabin, short bonnet, face almost flat across | plain panels, one black wave along the lower door (Tomari: waterline, Hiyori: rubbing strip) | everything that touches something is black plastic and can be replaced: lower bumpers, strips, mirror caps, handles |
| Tsurugane | a temple bell | long bonnet, short deck, shoulder rises over the rear wheel | full curves with one crisp fold | the driver sits on the line between the axles' loads: cabin behind the middle |
| Kaltenrode | a railcar | long wheelbase, level waist, blunt closed nose | tight, flat, one ridge at constant height | straight cuts and parallel edges where others use curves; no mark that needs explaining |
| Ridgemark | a farm truck on a dry lake | high waist, shallow cabin set far back | slab sides, pressed fields, square wheel openings | parts look bolted on and could be used on the pickup |
| Veltrani | a stooping falcon | cabin forward, nose low, highest point above the driver | hollow and full in turn, no straight line | every opening moves air; painted fake vents are forbidden |
| Shiranami | a breaking wave | slim bow, wide stern, wheels in the open at the front | thin skins over visible structure | the number roundel is part of the body, also on road cars |
| Averline (no car yet) | the horizon at sea | very long front end, cabin behind the middle, low glass | one unbroken surface, two colours meet at the shoulder | shut lines are hidden in the colour change |
| Atelier Vaucresse (no car yet) | an open clockwork | cabin as a drop, skeleton behind it | skin only where the air needs it | every blade, screw and number is visible on purpose |

## Lamps and wheels

| Maker | Front, seen at night | Rear, seen at night | Wheel |
|---|---|---|---|
| Kobune | two squares with round corners at the outer corners, indicator separately **below** them | two upright (Tomari) or lying (Hiyori) blocks with round corners | flat, closed, 4 broad arms or a holed steel disc |
| Tsurugane | slim eye that climbs outwards | one bell curve per side on a dark band | thin arms in pairs |
| Kaltenrode | an L per side: short leg outside, longer foot turned inwards at the bottom, above the bumper line | the same L upside down: arm on top, leg outside | six pairs of straight bars |
| Ridgemark | one upright rectangle per side in its own bolted box, outside a dark shadow gap | one upright block per side beside a framed panel | five short thick arms, visible nuts |
| Veltrani | three short barbs per side across the crest of the front wing | one feather per side rising outwards, above a falling row of five pipes | seven thin swept arms, one central nut |
| Shiranami | two small round lamps close together on the bow | a drawn wave per side | eight straight thin arms, one central nut |
| Averline | one level line over the full width | the same line | closed disc with a rim gap |
| Vaucresse | seven short rays per side | seven blades, lit at their edges | ring with fine minute marks |

Two makers never share a row. A new car must differ from every other car in lamp outline **and** in side view.

## What no car may have

These features belong to well-known real makers. Real names stay out of our files, so they are described only.

| Forbidden | Why |
|---|---|
| Two kidney- or nostril-shaped grilles side by side; window line that kinks forwards at the rear pillar | mark of one German saloon maker |
| One tall trapezoid grille from bonnet to bumper; four rings, star, or any ring row as badge | two further German makers |
| Seven upright slots; cross-shaped or crosshair grille | American makers |
| Three upright bars per tail lamp; row of lamps in a full-width dark band with four round lamps in front | two American coupes |
| Open mouth grille with a running or rearing animal | American and Italian coupes |
| Louvres or a scoop-shaped triangle behind the side window of a fastback | American fastback coupe; louvres on our cars belong to Tsurugane only |
| Long swept lamp strip on the wing crest; three exhaust pipes in the middle, in a row or as a triangle; slatted engine cover | Italian and German mid-engine cars, the closest risk for the Falcetta |
| Lamps inside a dark full-width front; roof that curves down to a tail with a buttress | American coupes around 1970, the closest risk for the Saltpan |
| Four round tail lamps on a coupe or wedge | one Japanese and one Italian sports car, one American one |
| Round lamps on raised wings, sloping tail and rear engine cover together | German rear-engine sports car |
| Y- or hexagon-shaped lamps, hexagon windows and vents | Italian wedge-shaped exotics |
| Boomerang side intake that starts in the door together with an eyelid lamp | British mid-engine cars |
| Spindle- or hourglass grille; three-point star of diamonds | Japanese makers |
| Vertical lamp strip that runs over the bumper edge at front **and** rear | American luxury maker, the closest risk for Kaltenrode |
| Upright temple grille, figure on the bonnet, rear-hinged rear doors | British luxury makers |
| Two-tone 1980s hatch with black lower half and pop-up lamps | Japanese hill-climb icon, the closest risk for the Hiyori |
| Bare tube frame as the outer shape without skin; front wheels of a 1950s kit car with a long bonnet and front engine | British light sports cars, the closest risk for the Isoshigi |

Also forbidden: real slogans, model numbers of real cars, tire lettering, racing liveries that quote a sponsor.

## Rules for every body

* **Frame** in the design files: x right, y forward, z up, metres, origin on the ground midway between the axles. The mesh contract uses (x, z, -y).
* **Skin first.** Every panel, lamp and window is cut out of `skin(x, y, z)`. Change numbers in the design file, not in the mesh.
* **Parts** of a runtime model, names as in the hero car. A `paint` part per panel, because dents work per part and swap whole parts:

| Part | Cars |
|---|---|
| `body`, `hood`, `trunk`, `bumper_front`, `bumper_rear` | all; `body` holds wings, pillars, roof, sills |
| `door_R`, `door_L` | all but the Isoshigi; mirror and handle are merged into the door |
| `door_rear_R`, `door_rear_L` | Hiyori, Markgraf (new names) |
| `side_R`, `side_L` | Isoshigi: outer skins of the tub instead of doors (new names) |
| `glass`, `trim`, `chrome`, `metal`, `plates`, `light_front`, `light_rear`, `light_indicator`, `interior`, `interior_accent`, `seats`, `steering_wheel` | all; merged by material |
| `wheel_tire`, `wheel_rim`, `wheel_disc` | one shared wheel, only for cars with equal tires: Yoiyami, Tomari, Hiyori |
| `wheel_FL_tire` ... `wheel_RR_disc` | Saltpan, Markgraf, Falcetta, Isoshigi: front and rear tires differ |
| `caliper_FL` ... `caliper_RR` | all |

* **Names with a meaning.** A part whose name contains wheel, tire, rim, disc, hub or caliper is moved with a wheel (`MeshCodec.wheelRole`). Never use these words for body parts.
* **Dents.** The people box takes 68 % of the half width; a door needs its own depth outside that. Edges longer than 25 cm are split at runtime, so put vertices along sills and rails.
* **Plates** 330 x 165 mm, flat, as separate faces of material `plate`; keep 9 cm of free, nearly flat metal beside them.
* **Doors** need a front shut line behind the front wheel opening; the hinge lies 5 to 8 cm inside the skin.
* **Tires.** `check.py` turns and lifts the wheel. Wheel wells must be hollow up to 10 mm below the skin above the wheel.
  Passed: full lock with 20 mm of lift, and full lift with up to 8 deg of steering. Full lock **and** full lift together does not fit on the Tomari
  (free up to 68 of 94 mm), Markgraf (56 of 74) and Hiyori (78 of 83). Bigger openings would look wrong; the picture of the wheel should be limited there.
* **Limits** 20 000 triangles and a reach of 3.27 m per part. Total budgets as for the hero car (`docs/VEHICLE_ASSET_PIPELINE.md`).

Traps when `exterior.py` is generalised: `carkit.surface.Skin` starts its rays 2.6 m from the origin, too close for the Markgraf (use `designs.kit.Skin`);
`exterior.uv` assumes 4.8 m of length; `HINGE_R`, `HOOD_HINGE`, `TRUNK_HINGE`, `HULLS`, lamps, spoiler and louvres are numbers of the Yoiyami.

## Tools

```
python tools/blender/designs/check.py [id ...]          # all cars about 40 s, exit code 1 on failure
python tools/blender/designs/sheet.py [id ... | lineup]  # pictures, about 30 s per car
```

`check.py` reads the catalogue files, so a changed wheelbase or tire fails here before anybody models it.

## Missing role

No car is a kei car (3.40 x 1.48 m) and none is a truck. Next body to propose: **Kobune Hakobu**, microvan of 3.395 x 1.475 x 1.90 m.
It would be the tallest and shortest shadow of all, useful for deliveries, traffic and police stops. Not another coupe.
