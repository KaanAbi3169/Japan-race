# First district: buildings and street furniture

State: generated data, tested offline. part of `World.build`. NOT RUN IN STUDIO. Reworked after a rejected review; the new
state is not yet accepted.
Code: `src/world/buildings`. Test: `tests/world_buildings.spec.luau`. Pictures: `tools/world/render_town.sh`, output in
`build/town` (plan, street views, one view per kind of building).

## Use

```luau
local town = Town.generate(net, function(x, z) return Ground.height(ground, x, z) end)
```

| Field | Content |
|---|---|
| `town.primitives` | parts for the world builder |
| `town.buildings` | per building: `use`, `purpose`, `sign`, `road`, `plot`, `floor`, `entrance`, `doors`, `facing`, `width`, `height`, `storeys`, `facade`, and `first`, `last` in `primitives` |
| `town.plots` | all plots, also the empty ones |
| `Town.STYLES` | per style: `color` {r, g, b}, `material` (name in `Enum.Material`), `damage`, `transparency` |

For the integration:

* Damage classes in the styles: `wall`, `pole`, `guardrail`, `ground`. `lamp` gets a real light in `WorldBuilder`.
* Group `surface` is solid ground to drive or stand on: forecourts (`asphalt`, `concrete`, `gravel`) and plinths.
* `wall_collider` is invisible, 1.2 m deep, and stands behind the thin garden walls.
* Wall signs carry `oneSided = true`: their back is inside the wall. `Primitives` and `WorldBuilder` do not use it yet.
* Bodies start 0.7 m below the lowest ground of the plot.

## Forecourts

Each forecourt is one solid terrace. Its front edge meets the outer edge of the sidewalk or, where there is only a verge,
the pavement (tolerance 7 cm, streets are curved). Sideways it follows the street; inwards it falls 1 % or rises just
enough to stay 4 cm above the terrain, at most 6 %. Steepest slope in the town: 2.8 %. Its sides reach into the ground.
Bay lines lie 1.2 cm above it. The kerb of the sidewalk itself (0.15 m) is not lowered: that belongs to the road parts.

## Outside stairs

Flight 4.1 m long and 2.8 m high in front of the gallery, landing 1 m at its upper end, open towards the gallery,
handrails on both sides. In houses with three storeys the second flight starts from a lower landing above the first
one. The test walks from the street to every door.

## Plot rules

| Rule | Value |
|---|---|
| Front line | paved edge + sidewalk of the class; 2.5 m where there is none; country houses 1 to 8 m more |
| Railway, river | 3 m beside the corridor, 14 m beside the river bed |
| Level crossing | 26 m square stays open to view |
| Fall inside a plot | at most 0.6 m, more only for plots deeper than 20 m, in proportion |
| Ground below or above the road | at most 1.2 m, otherwise no plot (embankments, bridges) |
| Density | full up to 90 m from the station, fading over the next 210 m |
| Order | landmarks, then streets from the station outwards, country roads last |
| Part limit | from 5300 building parts on, the remaining plots stay fields |

Plots follow from the network. If a road moves, plots move or disappear; nothing has fixed coordinates.

## Kit

Module 0.91 m (half a ken) for the main bodies, storey 2.8 m, shop floor 3.2 m. Printed by `render_town.luau -a table` on the real ground:

| Use | Buildings | Parts each | Solid parts, all |
|---|---|---|---|
| apartment | 14 | 47.9 | 28 |
| house | 95 | 20.0 | 170 |
| parking | 21 | 18.6 | 58 |
| shop | 91 | 20.2 | 101 |
| shrine | 1 | 33.0 | 8 |
| station | 1 | 55.0 | 8 |
| store | 3 | 35.0 | 6 |
| warehouse | 5 | 13.6 | 5 |
| workshop | 11 | 19.8 | 11 |

5937 primitives, 577 of them solid; 283 plots, 242 buildings, 21.8 parts per building, 662 parts of street furniture

| Use | Frontage, depth m | Recognised by |
|---|---|---|
| Shop | 6.6 to 11.2, 13 to 19 | shutter, glass or lattice front; own door to the flat above |
| House | 10.5 to 16, 13 to 19 | tiled roof, lower roof between storeys, garden wall or hedge, carport |
| Apartment | 15 to 21, 13 to 18 | galleries, one door per flat, outside stairs |
| Workshop | 15 to 21, 19 to 25 | two or three roller doors, office, tyres or a parking lift |
| Store | 26 to 30, 28 to 32 | glass front, parking bays, sign on a pole |
| Warehouse | 20 to 28, 24 to 32 | tall doors, small side door |
| Parking | 14 to 22, 13 to 18 | bays, wheel stops, pay machine |
| Station | 56, 64 | ticket hall with clock, square with bus shelter and taxi bays, platform at the track |
| Shrine | 24, 34 | gate, lanterns, hall |

Along the streets: utility poles with wires, lamps on main streets, small lamps on the poles of side streets, and one
large gate over the approach to the shrine (6.1 m to the lintel, about 4.7 m to the tie beam). A pole moves up to 9 m if its
wires would come within 0.4 m of a building; if that does not help, the span stays without wires.

## Repetition

A design is drawn again (60 tries) while something of the same use nearby has the same facade within 160 m or anywhere
on the same street, the colour of awning and sign not counted, the same sign within 60 m, the same
wall, storeys and roof within 70 m, or the same wall within 26 m. The test compares the parts themselves, also mirrored.
The three stores are one chain and look alike; they stand more than 300 m apart.

## Places for the game

Proposals, nothing is built for them yet.

| Place | Use |
|---|---|
| Station square, about 55 by 50 m | evening meet, start of town races |
| Workshop on south street, near the garage yard | repair point or first job |
| Stores | short stop, small meets |
| Gate over the shrine approach | visual start of the pass |
| Gravel lots | hidden parking, photo places |

## Sign texts

The keys are in `src/roblox/Localization.luau`. All names are inventions; a trademark check of the store name has not
been done.

| Key | German | English | Japanese |
|---|---|---|---|
| `sign.shop.bakery` | Bäckerei | Bakery | パン |
| `sign.shop.rice` | Reis | Rice | 米 |
| `sign.shop.barber` | Friseur | Barber | 理容 |
| `sign.shop.tofu` | Tofu | Tofu | 豆腐 |
| `sign.shop.noodles` | Nudeln | Noodles | そば |
| `sign.shop.coffee` | Kaffee | Coffee | 珈琲 |
| `sign.shop.books` | Bücher | Books | 本 |
| `sign.shop.hardware` | Eisenwaren | Hardware | 金物 |
| `sign.shop.bicycles` | Fahrräder | Bicycles | 自転車 |
| `sign.shop.liquor` | Getränke | Drinks | 酒 |
| `sign.shop.clinic` | Praxis | Clinic | 医院 |
| `sign.shop.pharmacy` | Apotheke | Pharmacy | 薬 |
| `sign.shop.laundry` | Reinigung | Laundry | クリーニング |
| `sign.shop.flowers` | Blumen | Flowers | 花 |
| `sign.shop.greengrocer` | Gemüse | Greengrocer | 青果 |
| `sign.shop.electrics` | Elektro | Electrics | 電器 |
| `sign.shop.watches` | Uhren | Watches | 時計 |
| `sign.shop.tea` | Tee | Tea | お茶 |
| `sign.shop.sweets` | Süßes | Sweets | 和菓子 |
| `sign.shop.stationery` | Papier | Stationery | 文具 |
| `sign.shop.diner` | Imbiss | Diner | 食堂 |
| `sign.shop.tailor` | Schneider | Tailor | 仕立 |
| `sign.garage.bodywork` | Karosserie | Bodywork | 板金塗装 |
| `sign.garage.tyres` | Reifen | Tyres | タイヤ |
| `sign.garage.engine` | Motoren | Engines | 自動車整備 |
| `sign.garage.electric_repair` | Autoelektrik | Auto electrics | 電装 |
| `sign.garage.inspection` | Prüfstelle | Inspection | 車検 |
| `sign.warehouse.north` | Lager Nord | North depot | 北倉庫 |
| `sign.warehouse.river` | Lager Fluss | River depot | 川岸倉庫 |
| `sign.warehouse.market` | Lager Markt | Market depot | 市場倉庫 |
| `sign.apartment_a` | Haus Aoba | Aoba House | あおば荘 |
| `sign.apartment_b` | Haus Minamo | Minamo House | みなも荘 |
| `sign.apartment_c` | Haus Hinata | Hinata House | ひなた荘 |
| `sign.apartment_d` | Haus Kaede | Kaede House | かえで荘 |
| `sign.apartment_e` | Haus Suzume | Suzume House | すずめ荘 |
| `sign.apartment_f` | Haus Yamabiko | Yamabiko House | やまびこ荘 |
| `sign.store.name` | Yorimichi | Yorimichi | よりみち |
| `sign.parking` | P | P | P |
| `sign.station` | Bahnhof | Station | 駅 |
| `sign.taxi` | Taxi | Taxi | タクシー |

## Known weaknesses

* Fields between the streets are empty: no trees, crops or fences.
* Side and back walls are plain; the detail is on the street side.
* No interiors. Open workshop doors are dark panels.
* Cars cross a 0.15 m kerb to reach forecourts beside a sidewalk.
* Gaps of 1.0 to 2.4 m remain between some solid parts; a car can get wedged there.
* With another seed the front edge of a forecourt in a curve can miss the pavement by up to 1 m, and the mix of
  buildings can lack a kind. Only the default seed is checked.
