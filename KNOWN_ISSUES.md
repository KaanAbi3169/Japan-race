# Known issues

Remove an entry when its check passes. Defects inside a module belong to its specification or a task.

## Nothing has run in Roblox Studio

All results come from command line tools. Studio runs on Windows and Mac only, not in the cloud container and not on a phone or tablet.
**Next:** the owner opens the built place on a computer or names a person who can (task T-02-12).

## Publishing is not possible yet

The stored key is accepted by Roblox but the check on 2026-12-24 found no `universe:publish` permission and no place or universe id.
**Next:** `DEPLOYMENT.md`, sections 1 to 3 (task T-00-08).

## The main branch is not protected

Anyone with write access can push unreviewed work to `main`.
**Next:** `DEPLOYMENT.md`, section 4 (task T-00-09).

## Editable meshes may not be enough for release

They fail in published games until **Enable Mesh / Image APIs** is switched on, and they have strict client memory budgets.
**Next:** measure one and eight cars in Studio; prepare uploaded meshes as the alternative.

## Publishing does not update some stored instances

The Assets API leaves `EditableImage`, `EditableMesh`, `PartOperation`, `SurfaceAppearance` and `BaseWrap` instances unchanged. Objects created
by scripts at runtime are not affected. **Next:** keep such instances out of the project file or publish them from Studio.

## Performance is unknown

No device has been measured and no baseline device is chosen. The numbers in `PERFORMANCE_BUDGETS.md` are targets.
**Next:** the owner names the oldest phone and tablet that should be supported.

## Tight left turn at street_middle

Vehicles that keep both axles on their path, as traffic does, clear the kerb. A rear axle that trails freely still cuts
it by 0.36 m (hero car) or 0.90 m (bus): a player has to swing out.

## Weather

* How night, rain and wet roads look, and what recolouring some thousand parts costs on a phone, is unknown.
  **NOT RUN IN STUDIO.**
* The reference times of races grow with the water on the road (7 to 12 %), estimated with a point mass, not with drivers.
  The menu shows the time for a dry road.
* The terrain beside the road feels wet and does not look wet: in rain grass and gravel lose grip without a sign. Paint and
  buildings do not look wet either.
* A gallery looks wet up to the end of its first road facet (30 and 10 m on the pass), although it is dry for the tires
  after 8 m. Shorter facets at the portals would fix it.
* Rain has no sound and tires throw no spray.
* The train and the barriers of the crossings cannot be hit.

## The district is untested in the engine

Terrain writing time, memory of 18 000 road parts, streaming at speed and the look of roads against terrain are unknown. The
stand-in models terrain only as a height per column. The river leaves the map through an open gap in the hills.
**Next:** a phone test. Half of the parts are persistent so that the road never lags behind a fast car; memory and loading
time of that are unknown. See `docs/world-design/streaming.md`.

## Open points of the physics review

* Negative camber never adds grip; real tires gain a few percent when leaned into the corner. The reviewer tested a
  formula, but it moves the figures of all cars, so it belongs to the tire calibration.
* With the clutch open, a pedal of 5 to 10 % slowly revs the engine up to the limiter.
* Skidpad figures above 100 m radius are a lower bound for weak cars.

**Next:** tasks T-02-03 (camber) and T-02-05 (engine).

## Open points of the vehicle review

* The `sport` compound suits the 2002 Yoiyami, the Markgraf and the Saltpan would come on better tires (T-02-03).
* Slicks are the best value of all parts. Events must check `streetLegal`, tire wear must reach the simulation (T-03-05).
* Race classes need a performance index computed by the server after every change of parts or settings.
* Repairing a wreck costs more than a new cheap car, and a player with one wrecked car and no money is stuck (T-09-01).

## Moving cockpit

* NOT RUN IN STUDIO: the turn of wheel, needles and pedals (`CarModel.setCockpit`) is tested in the CLI and drawn in Blender only.
* The dials have marks, no numbers: the Yoiyami LOD1 has 20 triangles of its budget left.
* Kaltenrode and Isoshigi have digital instruments, their screens do not change. The gear lever and the handbrake do not move.
* Speed beyond the scale (tuned cars) stops the needle at its end. The pedals are hardly visible from the seat.
* Look back from the cockpit sits behind the tail without a wall test: reversed against a wall the camera is inside it.
* Pedal arms end 8 to 16 cm short of any structure, hardly visible from the seat. `cockpit_check.py` does not notice a reversed `steer` row, the headless test does.
* The cockpit camera sits at the eye point of each car and looks 6 degrees down. Until the meshes are loaded it uses a rough place from width, height and length.

## Open points of the security review

* A speed hack just above the car's top speed can still win the oval alone. Needs a simulated lap time per car.
* A solo driver who crawls occupies an event until its time limit.
* A client that withholds its impact reports pays about half of the repair bill (the server infers the crash from the loss of speed).
* `ProvingGround.acceleration` stops after 6 s without a gain; one tuned Hiyori was measured 3 % too slow.
* Slipstream is not simulated. When it is added, check the speed bounds in `Race.luau` again.
* Replication, change of network owner and the order of shutdown are not checked in real Roblox.

## Route guidance

* In the turning loop of the lookout car park the text can change between "right" and "please turn round".
* Distances on the map tab are worked out when the menu opens and do not follow a rolling car.
* On a phone of 568 x 320 points the tabs are only 27 points high, the buttons of a row 31.

## Waiting for the ground

* A car whose device is silent for 10 s becomes passable, but still looks solid to others.
* A manipulated client can report just often enough to keep standing on the road as an obstacle.
* A driver whose passable car has somebody parked inside for 10 s is moved to the first station, in a race too.

## Traffic in the engine

* The hand-over from the client's copy to the server's wreck is tested in the stand-in only: ownership, a possible jump
  of the wreck and the feel of the crash need Roblox Studio with network delay. **NOT RUN IN STUDIO.**
* A manipulated client can throw a wreck it really hit, for 5 s and about as fast as its own car drove. That is as much
  harm as ramming with the car itself.
  That is one throw: it can still jump once by up to 15 m, and being put back does not undo what it pushed.
* A client that hides its reports drives through traffic, when it is quick. It hurts nobody else by that.
* About one in 200 honest crash reports is refused; the vehicle then vanishes instead of becoming a wreck.
* With one car parked in front of a junction and another just behind it, the junction can stay reserved for up to 40 % of
  the time; other vehicles still get through.
* Who drives off more than 3 s after green can meet a vehicle that already turns right. Braking avoids it.
* Several player cars that wait in a queue at a green light for more than 8 s can be taken for parked cars and passed.
* How much slower traffic drives in rain is a chosen value, not a measured one.
* The mesh bodies of traffic and police have only been judged in an own renderer, never in the engine: shading, the
  livery text on the mesh of the band, the mesh memory and the cost per frame are open. **NOT RUN IN STUDIO.**
* Without EditableMesh (switched off, no memory, or no opaque mesh content) all traffic stays boxes.
* A wreck keeps the boxes of the server for physics; each client draws the mesh shape over it. Until the meshes are
  loaded the boxes are seen. The meshes are not dented.

## Kerbs

* A car that scraped along a kerb was stopped dead at the joints of the pavement in the stand-in. The underside is now
  narrower than the wheels, so the wheels climb first. A car that lies on its side or is pressed down hard can still snag.
  How it feels on Roblox has to be tried: test plan, "Kerbs". **NOT RUN IN STUDIO.**

## Police (in the game, NOT RUN IN STUDIO)

* Balance is measured with simulated drivers only. Flat out 96 to 100 % get away, because these drivers never make a mistake in a
  bend; at 1.4 times the limit without stopping 8 to 21 %. Measure again with real driving, the settings are in `EmergencyConfig`.
* Pushing is recognised from delayed poses (shapes within 0.35 m). With real delay a slow push may be missed and the pushed one
  billed. A friend can push another car into units and nobody pays. **Next:** row 11 of the police test plan.
* "opponents idle" depends on the drawn opponents: with other random numbers and no unit on the map they pass a standing car at
  1.95 m (limit of the test 2.2 m). The police no longer draw a number of their own, the cause lies with the opponents.
* At the speed limit there is still about one stop per hour. Its causes are not checked by a test.

## Car bodies (NOT RUN IN STUDIO)

* Yoiyami: `designs/check.py` reports one failure, and it is meant to: at the full bump of the physics (90 mm) a front tire would reach 49 mm beyond the accepted wheel opening.
  The game draws at most 40 to 42 mm (`wheelRoom`), so it is not seen. Only a larger opening or a shorter travel would change it.
* Yoiyami: the three slots of the rear bumper end 28 mm deep on a dark sheet; no air passes through them.
* Tomari, distant model (LOD2, not used by the loader yet): the brow is a plain slab whose side ends stand open.
* Tires against hidden parts: Hiyori at full bump the top of all liners and, at the rear, the foot of the side trim; Markgraf at full lock the
  suspension struts (LOD0 only). Tomari at full bump the rear liners, LOD1 only.
* Tomari, Markgraf, Hiyori: the covers under nose and tail were missing altogether (this list called it "a visible step" in the undertray, which was wrong). Fixed;
  the validator looks from below now.
* Tomari: the upper shut line of the tail door still meets in a slight peak on the centre line; the glass below it is level now.
* Markgraf, distant model (LOD2, not used by the loader yet): an open slit of 3.1 cm2 in all is left.
* Hiyori, LOD1: the brown panel of the door cards was sunk into the card. The generator follows the card now; about two thirds of the panel lie free (1 039 of 1 567 cm2 seen
  square on from the cabin, 135 before), the rest is still behind the card or its armrest. Markgraf, same place: 120 of 227 cm2, 4 before.
* Falcetta, Saltpan, LOD1: highlights along the Falcetta's rear shoulder and lower door ripple slightly, and the seam
  between boot lid and rear pillar of the Saltpan looks a little wider than at LOD0.
* Falcetta: the drawn front wheel stops 17 mm, the rear 34 mm before the bump stop of the physics (`EDGE_ROOM`). The three lamp barbs are lit surfaces in the preview only; whether
  they can be told apart at night in the game is not checked.
* Falcetta: from straight ahead a barb (lamp and indicator together) measures 28 to 39 mm in an upright cut through its middle, but only 10 to 25 mm over the third nearest the
  middle of the car, where it runs out. LOD1: 25 to 30 mm in the middle of the upper two.
* All closed cars, distant model (LOD2, not used by the loader yet): the rubber around the windows is still see-through from inside.
* Seen from the cameras of players (`from_outside`, LOD0 and the game mesh, back faces culled; 100 rays are 9 cm2), below the tolerance and left as it is; the validator prints
  every place as `NOTE`. The road shows: Yoiyami 31 to 34 rays through the headlamps, 21 to 28 behind the mirrors, 13 at the front liner (LOD1); Falcetta 18 to 24 at the tail edge through the cabin, 9 at a
  door slot (LOD0); Markgraf 10 in the headlamp. Another part shows: Saltpan and Tomari the brake disc through the rim at the upper edge (102 and 29), Hiyori 71 at the dashboard
  (LOD0), Markgraf 58 at the door cards (LOD0). LOD2 is not checked this way: its panels have one side only, and the loader does not use it yet.
  Harmless: chrome of the engine through the cover (Falcetta, 61 rays) and in the headlamp (Yoiyami, 24). The Saltpan rims reach 102 of the 110 allowed rays.
* Yoiyami: at both ends of the dashboard, near (0.69, 0.60, 0.86), the folded edge of the red body shows in a spot of under 1 cm2 seen from the cockpit camera. No daylight.
* Yoiyami, LOD1: 46 triangles are left of the 32 000. Edges longer than 25 cm near nose or tail make a dent slower to build (`Deformation.refine`): with a finer floor
  below the intakes the headless scenario "dents in a pile-up" failed.
* Validator: a hole within 30 mm of the edge of a wheel opening is not reported. `BLACK_DEPTH` of the Saltpan (66 mm) applies to all its black trim, not only to the gap in the nose.
* Markgraf, LOD1: a tiny slit at the rear window corner near (0.62, -1.93, 1.10), under one pixel wide from 3 m, not seen from the chase view.
* Tomari, Markgraf, Hiyori, LOD1: at full lock and full droop a front wheel overlaps the hidden underbody trim by 18 to 37 mm; Hiyori rear at full bump the cabin sheet by up to 25 mm.
* Isoshigi: the drawn rear wheel stops 28 mm before the bump stop of the physics (`EDGE_ROOM`); the front wheels follow the physics.
* Isoshigi: damage still counts a left and a right door and a roof, which this car does not have. The zones are boxes and nothing depends on a part of that name; how the dents look on this car was not looked at.
* Isoshigi: wings and stays of the front wheels get no dents and vanish with a wheel that breaks off.
* Isoshigi: the arms of the front wheels do not move. The upright is drawn as a tall curved shield so that they end in it at every lock and lift; when the wheel travels they slide along it.
* Isoshigi: at the lower front corner of the rear wheel openings, near (0.78, -0.865, 0.13), up to 0.8 cm2 of the fold are seen from behind, and behind the wheels a slit of 0.2 cm2 is left.
  Both only from below the road, for example when the car lies on its roof; the validator leaves out the wheel openings.
* Isoshigi: from 3 cm above the road behind the car, 7 to 8 cm2 of the floor cover are seen from behind (x -0.34 to 0.55, y -1.55 to -1.29, z 0.13 to 0.16).
* Isoshigi, LOD1: the highlight on the flank between cockpit and front wheel ripples slightly.
