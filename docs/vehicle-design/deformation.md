# Visible dents

State: model, client view and tests exist and are wired into server and client. NOT RUN IN STUDIO, not run on a phone:
how it looks in the engine and what it costs there is open (`docs/STUDIO_TEST_PLAN.md`, section H).

Only the picture changes. Collision body, mass and driving never read it.

| File | Task |
|---|---|
| `src/damage/Deformation.luau` | pure: dent list and mesh in, mesh out |
| `src/damage/Codec.luau` | dent list as text, `dentsToText` / `dentsFromText` |
| `src/server/CarDamage.luau` | writes the text into the attribute `Dents` of the car model |
| `src/client/vehicle/DeformationView.luau` | which car gets which shape, when, and what if meshes are refused |
| `src/roblox/MeshLoader.luau`, `CarModel.luau` | build a part in a new shape, swap it in, put the original back |
| `tests/damage_deformation.spec.luau`, scenarios `dents*` in `tests/headless/smoke.luau` | the claims of this page |

## Same shape for everybody

The server sends no vertices. The attribute holds at most 12 dents of 22 hex characters each (264 characters), on the
codec grid, so a player who joins late or streams the car in gets it too. The full damage state still goes to the driver only.

`Deformation` uses only + - * / `sqrt`, `floor` and comparisons, no `sin`, `exp` or random numbers, and never walks a
table whose order could differ. The same list gives the same vertices to the last bit in the test.

## How a dent works

There is no lattice: every vertex of the mesh is moved directly. Edges longer than 25 cm that would have to bend are split
in halves first, up to four times; a sill has vertices only at its ends. That adds up to about
1,500 triangles per hit. A dent is a chain of three shears.

| Step | Direction | What |
|---|---|---|
| Press | along the push | the depth at the contact, falling to 0 at the end of the crumple zone; uneven by up to 45 % |
| Buckle | up | one large fold and small ones; nothing at the sill, full height from the middle of the body |
| Bulge | sideways, outwards | small folds |

Beside the contact the push is full on a plateau and falls as `(1 - v)^2 (1 + v)` to exactly 0. Creases are piecewise
linear, so sheet metal gets edges instead of waves. Below 5 % compression there are no folds.

| Push from | Deepest dent | Crumple zone |
|---|---|---|
| front, rear | 0.66 m | 1.35 m |
| side | 0.28 m | 0.45 m |
| above, below | 0.12 m | 0.30 m |

After the dents, a face that would be reversed or a needle becomes a rigid piece that moves with the mean of its corners.
Pieces grow until no such face is left. Normals keep the original shading and add the change of the surface; at a crease
the corner gets its own normal.

A number plate and its frame move as one flat piece. It takes the place and tilt that fit the metal behind it best and
stands off by at most 6 cm, so it can neither crumple nor vanish behind the grille.

## Bounds

* No step moves a point by more than 60 % of its distance to a guard, so nothing can enter one: a box around the people
  (68 % of the half width) and a cylinder around every wheel with 5 cm of room for steering and travel.
* Nothing is pushed below its own height or 12 % of the car height, whichever is lower.
* Lamps move with the body but are not creased. In the test they bend
  by less than 0.8 mm over 6 cm along the car, not zero.
* One dent moves a point by less than 0.8 m.
* A dent with a number that is not finite is ignored.

## On the client

Every 0.1 s the view compares attributes. Only the nearest 8 cars within 70 m (kept until 90 m) are shaped. A part is
rebuilt only if the dents that reach it changed, the parts closest to the newest dent first, with about 3 ms per frame.
One engine call can take longer than that. A repair or a car out of range gets clones of the original parts back at once.

* A shaped car counts as 10 m nearer than it is, so two cars side by side do not take turns for the eighth place.
* If a new hit arrives while a part is being built, the part is kept if the new hit does not reach it.
* An error is treated like a refusal and reported once in the output.

A part is built anew instead of edited: new `EditableMesh`, opaque content, `MeshPart`, then the editable is destroyed.
This is the path that already loads the car, it allows split normals, and no editable mesh stays in memory. Changed parts
have no collision, touch or query.

| Situation | Picture |
|---|---|
| `EditableMesh` not allowed or its memory budget used up | original meshes; hit panels pushed in by up to 5 cm and discoloured; tried again after 30 s |
| Car made of boxes | boxes get shorter on the side that was hit and discoloured |
| Text nobody can read | no dents |

## What the documentation says about EditableMesh

Read on create.roblox.com and compared with `.tools/globalTypes.d.luau`:

* Fails in published games until "Enable Mesh / Image APIs" is on. That switch belongs to the owner of the game.
* Clients have strict memory budgets, Studio and servers do not. **So Studio alone cannot prove that it fits.** The size of
  the budget is not documented. `CreateEditableMesh` returns nil when it is used up.
* At most 60,000 vertices and 20,000 triangles per mesh.
* `CreateEditableMeshAsync` gives a mesh of fixed size by default; `CreateEditableMesh` never does.

## Measured

In the `luau` command line with native code on the build machine while other work ran on it, pure part only, best of
several runs. A phone is slower, by how much is not known.

| What | Value |
|---|---|
| One hit, whole car | 15 to 27 ms, of that about 3 ms for splitting edges |
| 2 to 8 dents, whole car | 35 to 135 ms, spread over frames |
| Slowest single part of these cars | about 30 ms, spread over frames; in the worst wreck of the tests about 120 ms |
| Triangles | 26,300 to 28,100 instead of 24,900 |
| Kept per type of car | 427 KB of compact geometry |

Not measured: engine calls, memory of the new meshes, frame time.

## Not shown

* Broken glass and lamps, scratches, loose or missing panels, dents of traffic cars.
* At 100 km/h a door is not much deeper than at 50 km/h: the room of the people sets the limit.

## Accepted limits

Measured by the reviewer's scripts on the hero car:

* **Pole into a front wheel**: the wheel must stay free, so the wing above it gets only shallow wrinkles, about 6 cm deep.
* **Side hits look alike early**: the protected cabin stops the door after about 11 cm, reached near 30 km/h. The front levels
  off between 80 and 120 km/h. Damage values and repair costs keep growing.
* **Wheel travel**: with a wheel lifted 7 cm out of its place, single vertices of the inner lining can touch the tire after
  a hard hit. With the wheels straight there are none.
* **Full lock**: 25 of 630 single hits, nearly all at 90 km/h or more, leave trim up to 3.8 cm inside a steered front tire.
  Only the picture is affected. The guard is built for a straight wheel; a check for the steered wheel is open.
* **Triangle limit**: splitting long edges has no check against 20 000 triangles in a part. The hero car stays below 6 000.
* **Dents can become a little shallower**: the list merges close hits and drops the least important of more than 12. A
  spot can come back by up to 14 cm then; the mean is 3 cm. The damage values never improve through a hit.
* **Forged or overcrowded lists** can pull vertices of trim and lining that already lie in the protected space out of it;
  none enters it. Only the server writes the list.
* **Many hits per second on a slow phone**: parts that every new hit reaches are finished only when the series ends.

## Proposal: stiffness by material

Today all materials bend alike. A factor per part (first guess, to be judged by eye) could make them read differently:

| Part | Depth | Folds |
|---|---|---|
| Bumper cover | 1.0 | 0.3, soft and round, springs back partly |
| Bonnet, boot lid, door skin | 1.0 | 1.0 |
| Pillars, roof frame, sills | 0.4 | 0.2 |

Neighbouring parts then move apart at their edges, so the factor has to fade out towards the seams.
