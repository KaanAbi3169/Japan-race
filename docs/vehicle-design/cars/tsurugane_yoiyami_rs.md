# Tsurugane Yoiyami RS

2002, sport class, front engine, rear drive. The accepted hero car, described **as built**. Numbers: `tools/blender/designs/tsurugane_yoiyami_rs.py`, special shapes in `tools/blender/yoiyami/`.

![sheet](tsurugane_yoiyami_rs.webp)

The drawing shows the real skin; windows, rear lamp, plates and pedals are placed by eye. It does not show the louvres in the rear pillar, the bumper slots, the spoiler and the rear shut lines: for these look at `docs/screenshots/car_rear.webp`, the model as built, and `docs/screenshots/car_front.webp` for the nose. If drawing and model differ, the model counts.

## Character

A coupe that looks ready while it stands. The bonnet is long and low, the cabin sits behind the middle, and the shoulder swings up over the rear wheel like the edge of a bell. Nothing is aggressive except the stance.

## Hard points

Metres, x right, y forward, z up. Values from the design file and the manifest.

| What | Value |
|---|---|
| Length, width, height | 4.42, 1.78, 1.27; measured on the model 4.421, 1.780, 1.268, with mirrors 2.060 wide |
| Wheelbase, track front / rear | 2.54, 1.50 / 1.51 |
| Nose, tail (y) | +2.170, -2.250 |
| Tires | radius 0.316, width 0.235, all equal |
| Hubs, right side | (0.750, +1.270, 0.316), (0.755, -1.270, 0.316) |
| Wheel openings | circle, radius 0.352, centre z 0.322 |
| Driver, right-hand drive | x 0.36; eye (-0.40, 1.10), wheel hub (0.20, 0.772) as (y, z) |
| Pivots | `door_R` (0.80, 0.64, 0.55), `hood` (0, 0.79, 0.86), `trunk` (0, -1.64, 0.915), `bumper_front` (0, 1.95, 0.40), `bumper_rear` (0, -2.05, 0.45) |

## Panels, lamps, fittings

* Two doors, bonnet, boot lid, two bumpers, `body` with wings, roof and pillars. 26 runtime parts.
* Front: slim eye that climbs outwards, narrow slit under the bonnet edge, wide symmetrical lower intake, two corner intakes.
* Rear: one red bell curve per side on a dark band, amber and white line below; louvres in the rear pillar and three slots in the bumper.
* Two exhaust pipes on the right, low spoiler, body-coloured mirrors on black arms.

**Wheel.** Thin arms in pairs, yellow calipers. **Colour.** Red as built; proposed as further colours: Foundry Bronze `#8A6A3F`, Night Shift Blue `#1E2F4F`.
**Plate.** `REDLINE 330 / RS 24-07`.

## Interior

Modelled: bucket seats, steering wheel of 356 mm, right-hand drive, red accents. Details belong to T-04-04.

## Recognition

Beyond 80 m by the long bonnet and the small tail lip; at 40 m by the rising shoulder; at night by the bell curve.

## Originality

**May remind of:** a Japanese rear-drive turbo coupe around the year 2000.

1. The shoulder consists of two strokes that swap in the door, not one continuous line.
2. One bell curve per side at the rear, no round lamps.
3. Louvres in the rear pillar and upright slots behind the rear wheels.

**Remaining risk.** Medium: the proportions are those of the whole class. The dark band at the rear is close to common practice.

## Known difference to physics

* Measured with the rules of `designs/check.py`: at full bump (90 mm in front, straight ahead) the front tire stands 48 mm beyond the edge of the wheel opening and only 2 mm behind the sheet above it. At full lock it is free at ride height, but passes through the sheet by about 43 mm at full bump.
