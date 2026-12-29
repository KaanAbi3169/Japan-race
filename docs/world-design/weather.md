# Day, night and weather

State: model, client view and tests exist and are wired into server and client, see "Wiring". NOT RUN IN STUDIO, not run
on a phone: how it looks and what it costs is open. All rates are game values, not measured weather.

| File | Task |
|---|---|
| `src/world/Weather.luau` | pure model: seed and shared time in, `State` out; galleries; writes the physics environment |
| `src/client/weather/Look.luau` | pure: how a state looks, as numbers |
| `src/client/weather/WeatherView.luau` | the view; owns the five modules below |
| `Sky`, `WetRoad`, `Rain`, `Cover`, `Lamps` | light and clouds, wet ground, falling drops, "is there a roof?", street lamps |
| `tests/world_weather.spec.luau` | the claims of this page |

## One state for everybody

`Weather.at(Weather.new(seed), workspace:GetServerTimeNow())` depends on the two numbers and nothing else. The server
picks the seed and names it once; after that nothing is sent. A player who joins late computes the same state. Client
clocks differ by the error of `GetServerTimeNow`; at the fastest change of the film 0.1 s is 0.004 mm.

The same `State` table goes to `Weather.apply` (tires, air, wind) and to `WeatherView.update` (picture).

| Field | Unit | Remark |
|---|---|---|
| `hour`, `sunElevation`, `daylight` | h, rad, 0..1 | sun of an equinox at 35.4 degrees north, up from 6 to 18 |
| `cloudCover`, `fog` | 0..1 | the picture turns fog into haze; how far one sees then has to be measured in Studio |
| `rain`, `waterDepth` | mm/h, mm | film on a road under open sky, unit of `Environment.waterDepth` |
| `airTemperature`, `roadTemperature` | degC | about 7 to 25 and 5 to 45; no ice |
| `wind` | m/s | the way the air moves, 0 to 9; gusts of 15 % |
| `streetLamps`, `carLamps` | on or off | street: sun below 3 degrees, earlier under clouds; car: also in rain and mist |
| `rainIn`, `rainEnds` | s | forecast, exact |

## Clock

One day takes 36 minutes.

| Game time | Real time |
|---|---|
| 5 to 7 dawn | 5 min |
| 7 to 17 day | 10 min |
| 17 to 19 dusk | 5 min |
| 19 to 5 night | 16 min |

Reasons: visits last 10 to 30 minutes and the art direction wants late evening, night and first light. The sun is down for
58 % of the time and every visit of 30 minutes contains night, but also another light. The first and last light pass at
less than half the speed of the day, because they are the best to look at. The start of the day comes from the seed, so
someone who plays every evening at the same time does not always get the same hour.

## Weather

Time is cut into slots of 20 minutes. Five slots hold clear, fair, overcast (or mist, 40 %), shower and rain once each in
random order. So rain cannot stay away: the longest pause is about two hours. Simulated over 30 seeds and one real day each:

| Share | Value |
|---|---|
| It rains | 12 % |
| Road is wet (> 0.02 mm) | 16 % |
| A 30 minute visit meets a wet road | 65 % |

| Kind | Peak | Duration | Film |
|---|---|---|---|
| Shower | 2.5 to 6 mm/h | 4 to 6 min | up to 0.4 mm: less grip, no aquaplaning |
| Rain | 10 to 35 mm/h | 6 to 8 min | 0.5 to 1.2 mm: aquaplaning begins at high speed |

Clouds arrive 4 minutes before the first drop and stay 4 minutes after the last. Rain needs 100 s to full strength.
There is no lightning: nothing in this system flashes.

## Water film

    d(film)/dt = 3 * (rain - drain(film)) / 3600 - drying        mm/s
    drain(film) = (film / 0.15) ^ (1 / 0.59)                     mm/h
    drying      = 0.0006 + 0.0004 * (0.5 + 0.1 wind) * (e(road) - humidity * e(air))

* The steady film `0.15 * rain ^ 0.59` is the Gallaway formula for 5 m of flow, 2 % crossfall and 0.8 mm texture. Texture
  is not subtracted, because the tire model counts 0.5 mm as fully wet.
* Water moves 3 times faster than in reality. A real road needs an hour to dry, a visit has no such hour.
* Drying: spray by tires, plus evaporation by vapour pressure (Magnus formula, kPa). A road in the sun dries faster than
  one at night, a breeze helps. Observed: 1 to 5 minutes after the last drop.
* Integrated in steps of 4 s from the first drop of the slot and read by linear interpolation. Every slot starts dry, and
  the test proves with its own integration that the worst case is dry before the slot ends. So the past before the slot
  cannot matter, and neither can frame rate or time of joining.

Grip comes from `Tire.gripFactor` alone. Hero car, 100 km/h to 0, simulated: 39.2 m dry, 52.0 m with 1.05 mm.

## Shown water = simulated water

* The road shows `film * exposure`, the tires feel `film * exposure`. The look has steps of 0.05 mm, rounded up: a road that
  is wet for the tires never looks dry.
* `Weather.exposure` is 1 under open sky and falls to 0 within 8 m behind the portal of a gallery: for the tires the road is
  dry from there on. A road facet has one look, that of its wettest corner. So a gallery can look wet where it already
  is dry, never the other way round. The facets at the two ends of the gallery on the pass are 30 and 10 m long: 40 of its
  70 m look wet, the 30 m between them dry.
* A new step runs outwards from the camera, 80 parts per frame, up to 600 m. Near the car it is there within a few frames.
  When the camera has moved 64 m, or jumped, the wave starts again at the new place.
* A part that streams out and back is painted again from its colour as built.
* Parts with their own `WaterDepth` (wet strip of the proving ground) keep it: physics takes the larger of the two.
* Not true beside the road: grass and gravel of the terrain have less grip in rain and look dry. Paint and buildings do not
  look wet either. Ground under roofs of buildings counts as open sky for the film, in
  the picture and in physics alike.

## Rain and roofs

Five boxes above the camera emit streaks of the default particle texture, as the Roblox page on particle emitters
describes for rain. No asset is used. They run ahead of a moving car. A box below a roof emits nothing. Tests: gallery from
the plan, building roofs (parts named `roof_...`, they cannot be hit by rays) from a grid of 16 m, and one ray per 0.1 s.
In the cockpit view the box in the path of the car is off.

Budget: 90 drops per second and box, below the 100 that Roblox grants per emitter on a phone; about 400 alive at once in the
heaviest rain. Reduced motion: a third of the drops, shorter, vertical.

## Wiring

* Server (`GameServer.createRemotes`): attributes `WeatherSeed` and `WeatherShift` on the remotes folder, a random seed for
  the district. The proving ground stays dry at 20 degrees, because its expected figures need that. Attributes of the same
  name on the workspace give any world a chosen moment.
* Client (`ClientMain`): one state per physics step, for `ChassisAdapter.weather` and `exposure`, for `WeatherView` and for
  the lamps of the traffic. Head lamps follow `carLamps` until the driver presses the button.
* Headless scenario "district weather" compares a dry day with rain at night. It also compares the part under the car with
  the film of the tires, on the open road, while the film changes and in the gallery, and the weather of two players, one
  of whom joins late. All other district scenarios run on a dry day.

## Open

* Studio and phone: brightness at night, look of the drops, cost of recolouring some thousand parts during a rain, cost of
  the lamps, whether `Reflectance` shows on asphalt in every quality level.
* Reference times of races grow with the mean wetness during the race (`Rewards.reference`), estimated with a point mass.
* Traffic does not slow down in rain.
* Rain has no sound; tires throw no spray.
* Ideas: water carried out of galleries, puddles in ruts, ice in the shade of the pass (needs a season first).
