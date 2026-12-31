# Portability

Goal: a later standalone game reuses rules, data and source assets. It does not try to run the Roblox place elsewhere.

| Area | Class | Later work |
|---|---|---|
| `src/physics`, `src/damage`, `src/vehicles` logic | reuse or port | Luau is an embeddable MIT-licensed language; run it, or port to C++ or C# against the same tests |
| `src/core`, `src/shared` | reuse with the above | Only needed if Luau stays |
| Vehicle data, economy, missions, texts | reuse | Export to JSON |
| Test expectations | reuse | Hand calculations and reference traces define correct behaviour for any port |
| `src/network` codecs and validation | port | Layouts stay useful; transport changes |
| `src/world` rules and graphs | reuse or port | Rendering and streaming are separate |
| Blender sources and GLB | reuse | Higher-detail textures and levels of detail for the target engine |
| Audio sources | reuse | Mixing is rebuilt |
| `src/roblox`, `src/client`, `src/server` | reimplement | Depends on Roblox instances and services |
| Chunked mesh modules | drop | Exists only for Roblox `EditableMesh` |
| Interface, lighting, effects | reimplement | Layouts, colours and wording carry over |
| Roblox data stores, Robux products, matchmaking | reimplement | Own accounts, payments, moderation and legal duties |
| Creator Store or licensed Roblox audio | replace | Licence may not extend beyond Roblox |

## What a host engine must supply

`Vehicle.step` needs body state, controls, a ground query, environment and time step, and returns force and torque.
Everything is in SI units with -Z forward. A new host therefore implements:

1. ray query with distance, normal, surface and velocity,
2. rigid body integration and contact events,
3. input to `Controls`,
4. storage with versioned profiles and exclusive sessions,
5. rendering of deformation from impact records.

## Keeping it portable

* Pure packages run in the `luau` command line; the check runs all their tests there.
* No Roblox type in data files. No unit without a name.
* Source assets are kept in open formats, not only as uploads.
* Saved player data does not transfer between platforms automatically. That needs consent and a legal review.

State: the pure packages run outside Roblox today. JSON export exists for vehicle specs. No other engine has been tried.
