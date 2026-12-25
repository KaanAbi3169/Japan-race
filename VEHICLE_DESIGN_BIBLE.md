# Vehicle design bible

Owner of the data: `src/vehicles/**`. All driving figures here are **simulated** in the plain Luau CLI
(`benchmarks/vehicles.luau`), not measured on real cars. NOT RUN IN STUDIO.

## 1. Rules

* Makers, models, logos and stories are fictional. A car may be plausible for its class; it must not
  imitate the shape, name, badge or slogan of a real product.
* `src/vehicles/catalog/<id>.luau` is the only place for physics data. JSON in `data/` is generated.
* Never tune a number until a test passes without knowing why. Find the physical reason first.
* Generated figures carry `source = "simulated"`; nobody types a performance figure by hand.

## 2. Makers (`Manufacturers.luau`)

| Maker | Segment | Identity marks | Engines | Tuning character | Cars |
|---|---|---|---|---|---|
| Kobune | budget urban, Japan | wide-set rounded square lamps, single wave crease | small NA fours | little power, big gains from weight and tires | Piko, Sanpo |
| Tsurugane | Japanese sports | bell-curve shoulder line, four separate ring lamps | compact turbo fours | deepest tuning tree | Setsuna RS |
| Kaltenrode | European performance saloons | vertical twin-slat grille, rail-like waist line | twin-turbo sixes and eights | boost comes easily, mass and heat limit | Markgraf V8 |
| Ridgemark | American muscle | full-width shadow-gap grille, twin hood ridges | big NA V8s | superchargers; tires must follow | Drover 7.0 |
| Veltrani | Italian exotics | single-arc roof, feather side intakes | high-revving NA V10/V12 | aero and chassis, little engine headroom | Falcetta |
| Averline | international premium | uninterrupted horizon light bar | refined sixes, electric | comfort biased | planned |
| Atelier Vaucresse | hypercar atelier | exposed skeleton spine, seven-blade tail | twin-turbo V8 with electric axle | factory programmes only | planned |
| Shiranami Racing Works | motorsport builder | wave-shaped roll hoop, number roundel | NA racing fours | everything adjustable | Isoshigi |

Logos, history, philosophy, families and price ranges are in `Manufacturers.luau` / `data/manufacturers.json`.

### Name check

**This is no legal trademark clearance.** Before a public release a professional search in the relevant
registers (at least JP, EU, US, CH; classes 9, 12, 28, 41) is required.

Method, 2026-12-24: one general web search per name for existing car, motorcycle or tire makers
(`"<name>" car OR motorcycle OR tire manufacturer`), plus a Japanese-script query for Kobune and
Shiranami and a second trademark/game query for Veltrani and Averline. No trademark register was queried.

| Name | Result |
|---|---|
| Tsurugane, Kobune, Kaltenrode, Ridgemark, Veltrani, Vaucresse, Shiranami | no vehicle or tire maker found |
| Averline | no vehicle maker found; an aggregator lists a cancelled US class 9 mark (AVERMETRICS LLC, reg. 5465149) and similar marks exist ("Aveline", "Avline"). Weakest name, first candidate for a change |
| Brannock, Colbrannan | rejected (Brannock is a known measuring-device brand) |

The search engine returned many loosely related pages, so "nothing found" is weak evidence. **Model names
were not searched.**

## 3. Cars

| Car | Class | Drive | PS | kg | 0-100 s | 0-200 s | 1/4 mile s | Top km/h | 100-0 m | Lateral g | PI |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Kobune Sanpo 1600 | starter | RWD | 82 | 1040 | 12.92 | - | 18.99 | 167 | 48.1 | 0.72 | 274 E |
| Kobune Piko 1.2 | city | FWD | 90 | 950 | 10.55 | - | 17.62 | 185 | 45.1 | 0.83 | 345 D |
| Tsurugane Setsuna RS | sport | RWD | 279 | 1310 | 6.22 | 18.46 | 14.29 | 274 | 39.1 | 0.93 | 542 B |
| Ridgemark Drover 7.0 | muscle | RWD | 505 | 1780 | 5.65 | 14.98 | 13.51 | 297 | 40.3 | 0.89 | 566 B |
| Shiranami Isoshigi | track | RWD, mid | 230 | 640 | 3.77 | 12.46 | 11.74 | 236 | 30.2 | 1.17 | 678 A |
| Kaltenrode Markgraf V8 | performance_sedan | AWD | 599 | 2040 | 3.93 | 11.54 | 11.82 | 339 | 40.5 | 0.86 | 631 A |
| Veltrani Falcetta | exotic | RWD, mid | 600 | 1520 | 3.77 | 9.55 | 11.29 | 339 | 32.5 | 1.05 | 704 S |

Conditions: 20 degC, dry asphalt, ABS/TC/ESC and automatic shifting on. Lateral g: best sustained value on a
50 m radius circle. PI = weighted geometric mean of the five disciplines against a reference car (= 500),
squashed to 0..1000; classes E <300, D <400, C <500, B <600, A <700, S <800, X.

## 4. Why these ranges

The ranges in `tests/vehicles_performance.spec.luau` are engineering expectations for the class, not
quotations from a source:

* **Power sets the lower bound.** 0-100 needs at least `m v^2 / (2 P)`; the catalog cars need 1.9-2.8 times that
  (shifts, grip, curve shape). The bound itself is a separate test.
* **Tires set braking and cornering.** Economy tires about 0.8 g, touring 0.85-0.9 g, sport 0.9-1.0 g,
  semi-slicks with downforce above 1.05 g.
* **AWD wins the start, power-to-weight wins above 100 km/h.** Markgraf and Falcetta have equal power;
  the Falcetta is 25 % lighter and clearly faster to 200.
* **Drag sets top speed.** At top speed 75-102 % of peak wheel power must be used.
* **Downforce shows only at speed.** 150 m versus 50 m radius gains more than 10 % on winged cars only.

## 5. Plausibility limits (`SpecAnalysis.luau`, enforced by tests)

| Check | Production car | Tuned |
|---|---|---|
| Ride frequency | 1.0-2.2 Hz | up to 4 Hz |
| Damping ratio | 0.25-0.7 | 0.15-1.1 |
| Front brakes reach the tire limit | error if not | warning |
| Rear locks first (static margin < 0.85) | error | warning |
| Clutch capacity / peak torque | >= 1.05 | warning, clutch slips |
| Cooling at full power, 100 km/h, 20 degC | >= 1.0 | warning, engine heats up |
| Yaw index, inertia triangle, tire load, shift point, engine position vs. weight | error | error |

## 6. Tuning (`TuningParts.luau`, `Tuning.luau`)

`Tuning.apply(base, { parts, settings })` returns a **new** spec and never changes the base. 57 parts: 52
functional, 5 cosmetic. Each functional part has one simulated proof in
`tests/vehicles_tuning_parts.spec.luau`; a part without proof fails the test.

* Prerequisites: stage 2 ECU needs intake and exhaust, stage 3 and the big turbo need forged internals, etc.
* One part per slot; duplicates and misfits (turbo parts on NA cars, front LSD on RWD) are rejected.
* Consequences are physical. Example Drover with supercharger: the stock clutch slips by about 120 rad/s in
  4th gear, and a summer full-load climb (35 degC, 18 deg) ends at 117 degC against a limit of 112 degC; with
  race clutch and radiator there is no slip and 89 degC.
* Settings (springs, dampers, camber, toe, ride height, diff, boost, wing, final drive, brake bias) are
  locked until a part unlocks them. All input is validated and safe to receive from a client.

## 7. Vehicle record (`VehicleRecord.luau`)

Pure, versioned, JSON-serialisable. Fictional 17-character VIN: `0` + maker (2) + model (5) + check digit +
year + plant + serial. The leading 0 is not assigned to any country, so no VIN can belong to a real car. The
check digit (ISO 3779 / North American rule) detects every single wrong digit. Histories keep the latest 40
entries, track records 64; lifetime totals are never lost. Previous owners are stored without player identity.
Market value: age, distance, wear, accidents, owners, wins, and 40 % of the parts price.

## 8. Adding a car

1. Write `catalog/<id>.luau`; set `enginePosition`; use `TireCompounds.fit`.
2. Add the entry in `Catalog.luau` and set the family to `available` in `Manufacturers.luau`.
3. `tools/export_vehicle_data.sh`, add the class range with its reason, run `tools/check.sh`.

## 9. Known limits

* No electric car: the automatic clutch launches by engine speed, which is wrong for a single-speed motor.
* Negative front camber brings no grip in the tire model: 0 to -2 deg costs up to 1 %, -4 deg up to 3 %. A real car on sport tires has an optimum around -2 to -3 deg.
* Wear in the vehicle record does not reach the simulation yet; `src/damage` owns `Condition`.
* On circles of 200 m and more `ProvingGround.skidpad` gives no steady-state value for the Setsuna RS: at 200 m
  it reports 0.96 g at 107 km/h, but v^2/r is only 0.45 g (probably a slide counted as cornering).
* Averline and Vaucresse have no cars yet.
