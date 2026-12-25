# First district: buildings and street furniture

State: generated data, tested offline. NOT RUN IN STUDIO, not yet part of the built world, not reviewed.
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

What the integration has to do:

* Add `Town.STYLES` to the styles of `WorldBuilder`. Damage classes: `wall`, `pole`. `lamp` exists there already and
  gets a real light; `line_yellow` comes from there.
* Group `marking` is paving: it lies 2 to 7 cm above the terrain (up to 12 cm more where the ground is uneven) and does
  not collide. Cars stand on the terrain below.
* Bodies start 0.7 m below the lowest ground of the plot.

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
| Part limit | from 5150 building parts on, the remaining plots stay fields |

Plots follow from the network. If a road moves, plots move or disappear; nothing has fixed coordinates.

## Kit

Module 0.91 m (half a ken) for the main bodies, storey 2.8 m, shop floor 3.2 m. Printed by `render_town.luau -a table` on the real ground:

| Use | Buildings | Parts each | Solid parts, all |
|---|---|---|---|
| apartment | 14 | 32.8 | 14 |
| house | 95 | 19.2 | 170 |
| parking | 21 | 19.3 | 0 |
| shop | 91 | 20.1 | 91 |
| shrine | 1 | 33.0 | 5 |
| station | 1 | 53.0 | 2 |
| store | 3 | 35.0 | 6 |
| warehouse | 5 | 14.0 | 5 |
| workshop | 11 | 20.6 | 11 |

5679 primitives, 486 of them solid; 283 plots, 242 buildings, 20.7 parts per building, 675 parts of street furniture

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
large gate over the approach to the shrine (6.6 m to the lintel, 5.1 m to the tie beam).

## Repetition

A design is drawn again (60 tries) while something of the same use nearby has the same facade within 160 m, the same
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

Keys are not in the localisation files yet. Until they are, signs show whatever `Localization.text` returns for a
missing key. All names are inventions; a trademark check of the store name has not been done.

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
| `sign.shop.laundry` | Reinigung | Laundry | 洗濯 |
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
| `sign.warehouse.river` | Lager Fluss | River depot | 川倉庫 |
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
* Outside stairs meet the gallery without an opening in its railing.
* No interiors. Open workshop doors are dark panels.
* Forecourts beside a sidewalk lie about 0.5 m below its top; whether a low car crosses that edge cleanly is untested.
