# Test report

Only results of commands that were actually run. **Nothing has been executed in Roblox Studio, on a phone, or on a console.**
A pass below means the pure Luau code behaves as tested in the plain `luau` CLI, or that the place file builds and type-checks.

## Full check with the first district, 2026-12-29

`tools/check.sh` on a clean export of the commit that carries this report (cloud container, Linux).

| Stage | Result |
|---|---|
| Types of pure packages, format, lint | passed |
| Rojo build and type check against the Roblox API definitions | passed |
| Headless scenarios against a stand-in for the Roblox API | 964 checks passed, 0 failed |

The stand-in is our own model of the engine. It finds wrong API use and broken wiring, it does not prove behaviour on Roblox.
Its scenarios include a new player, buying and tuning a car, repair, a complete quarter mile race with prize, saving, a refused
data store, a profile taken over by another server, shutdown, all places of the district, a complete race on the town circuit steered
through the touch controls, a crash with traffic seen by two players, the street map, and rain at night against a dry day.

| Package | Passed | Failed |
|---|---|---|
| core | 100 | 0 |
| damage | 80 | 0 |
| localization, shared | 7 | 0 |
| network | 54 | 0 |
| physics | 69 | 0 |
| profile | 56 | 0 |
| race (rules, opponents) | 101 | 0 |
| traffic view against the stand-in | 11 | 0 |
| vehicles | 141 | 0 |
| cockpit (angles of steering wheel, needles and pedals, damping, respawn) | 14 | 0 |
| world (district, traffic, weather, buildings, route guidance, streaming, police rules) | 357 | 0 |
| **Total** | **990** | **0** |

## Simulated performance of the first car

Tsurugane Yoiyami RS on the virtual proving ground (`tests/vehicles_performance.spec.luau`). These are simulated values, not measurements in the game.

| 0-100 km/h | Top speed | 100-0 km/h | Lateral grip |
|---|---|---|---|
| 6.22 s | 274 km/h | 39.1 m | 0.93 g |

## Independent reviews

| Subject | Verdict | Covers |
|---|---|---|
| Architecture (T-00-02) | accepted | document against code |
| Core (T-01-01) | accepted | offline only |
| Shared units (T-01-02) | accepted | offline only |
| Physics core (T-02-01) | accepted | offline only, after a fix for pulling away on snow |
| Damage (T-03-01) | accepted | offline only |
| Vehicles, tuning parts (T-04-01, T-04-09) | accepted | offline only |
| Profile, workshop, race rules | accepted as modules | offline only |
| Garage, profiles and races on the server, security | review running | |
| Design sheets of all seven cars (T-04-02) | rejected once (names and resemblances), then accepted | judged by eye and from memory; no trademark check |
| Hero car model (T-04-03, T-04-06) | accepted | loading, light and look in the engine open |
| Road network (T-05-01) | accepted in the second review | offline only, first review found eight points |
| Terrain and world integration (T-05-03) | accepted in the third review | offline only, small points open |
| Racing opponents (T-07-02) | rejected twice (cars behind an idle player were taken out, blocked players punished, a car left on the grid stayed), accepted in the third look | stand-in only; contact, ownership and frame time open |
| Vegetation (T-05-03) | rejected twice (bare mountain and slow planning on phones, invisible solid trunks), accepted in the third look | stand-in and Blender only; frame time on phones unknown |
| Buildings (T-05-02) | accepted in the second review | offline only, for the default seed |
| Weather (T-05-04) | accepted, follow-ups done | offline only |
| Traffic wiring, crashes with traffic | accepted in the second review, follow-ups done | stand-in only |
| Visible dents (T-03-03) | accepted, follow-ups accepted | stand-in only; engine cost and the mesh memory of phones are unknown |
| Car body generator and Hiyori 1600 (T-04-11, first of six cars) | rejected once (hole in the A-pillar the validator missed, wavy rear pillar), accepted in the second look | meshes and stand-in only; five cars not built |
| Tomari, Markgraf V8, rebuilt Hiyori 1600 (T-04-11, three of six cars) | rejected twice (exhaust through the bumper, tires in the cabin, no covers under nose and tail, daylight beside the rear seat), accepted in the third look; the validator now looks from below and from inside | meshes and stand-in only; the other three cars came later |
| Saltpan 7.0, Falcetta, door cards of Hiyori and Markgraf (T-04-11, five of six cars) | accepted in the first look with one finding to fix (slit in the foot well of the Falcetta, see KNOWN_ISSUES); planted holes near the wheel openings are found at LOD1 | meshes and stand-in only; lamps at night not checked; the Isoshigi came later |
| Isoshigi, foot well of the Falcetta (T-04-11, six of six cars) | rejected once (push rod ended in the air, front arms short of the wheel, seat edge inside out, hole ahead of the rear wheels), accepted in the second look; the validator now also looks into the foot wells, checks rod ends and finds shells that are inside out | meshes and stand-in only; dents on this car not looked at |
| Yoiyami repair, window rubber seen from inside, Saltpan leftovers (T-04-11) | rejected once (front intake lost its floor), accepted in the second look; all exemption lists of the Yoiyami are gone, the validator now looks from outside with back faces culled | meshes and stand-in only; no dedicated test for flickering surfaces |
| Bodies of traffic and police cars (T-04-11) | rejected once (floating mirrors, wreck shape one physics step late, eight planted faults unnoticed), accepted in the second look: 890 to 1 128 triangles, 17 parts at most, no gaps between solids | stand-in only; shading, livery text on the mesh, memory and frame cost need Studio; the test does not notice when the follower stops while other wrecks remain |
| Moving cockpit of the seven cars (T-04-04) | rejected once (rim hid needles in three cars, pedals went through the bulkhead in four, look-back blocked, planted faults unnoticed), accepted in the second look: 0 of 1 110 samples of any needle hidden, pads at least 8.9 mm clear, no contact of the wheel at 120 angles | wheel straight only; night and wet, frame cost and the engine itself need Studio |
| Police (T-06-05) | rules accepted; in the game rejected twice (victims of a shove paid, blows as a free pass), accepted in the third look | stand-in and simulated drivers only; real delay, contact and frame time open; fire and ambulance missing |
| World streaming (T-05-05) | rejected once (server freeze, permanent block), accepted in the second review | stand-in only; region size and transfer rate are assumptions |
| Traffic rules (T-06-03) | accepted in the third review, follow-ups accepted | offline only |
| Route guidance | rejected once for the garage yard, code accepted in the second review | offline only |

## Not tested

* Everything that needs the engine: contacts, suspension on real parts, network ownership, streaming, touch controls, data stores, frame rate, memory. The plan is in `docs/STUDIO_TEST_PLAN.md`.
* Several players at once.
* Whether long German and Japanese texts fit into the menu on a real phone.
