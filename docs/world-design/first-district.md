# First district: road plan

State: road data and geometry exist and are tested offline. No building, terrain, traffic or Roblox part exists.
NOT RUN IN STUDIO. Place names are open; the names here say what a road does.

![Road plan](first-district.png)

A small town lies between a river and a mountain. The garage yard is at its south-west edge. From there every road is
at most a few minutes away, and three loops start at the bypass: through the town, along the river, over the pass.
Driving every road once at its speed limit takes about 30 minutes; 20.5 km of road, 2.0 km wide, 2.2 km deep.

## What each part feels like

| Part | Driving character | What the player learns |
|---|---|---|
| Garage yard | paved lot, two exits | first metres, turning round |
| Station streets | blocks of 80 to 110 m, 30 km/h, two one-way alleys, signals | clutch, corners at walking pace, patience |
| Temple lane | 6 m wide, eight short bends | placing the car between walls |
| Bypass | four lanes, long 190 to 700 m curves, two bridges over the railway | speed, braking for signals |
| Foothill road | fast two-lane link along the slope | flow, short cuts between the loops |
| Riverside road | open sight, two bridges, level crossing | rhythm, wind later |
| Pass | 6.3 km, 224 m climb, eight hairpins, short tunnel at the crest | weight transfer, brake heat |
| Old lane | narrow, concrete, 6 %, joins the pass above its first hairpin | a second way up, hill climb practice |

## Roads

Printed by `luau tools/world/render_district.luau -a table` from the generated network.

| Road | Class | Length m | Lanes | Paved m | Limit km/h | Height m | Tightest radius m | Steepest % |
|---|---|---|---|---|---|---|---|---|
| bypass | bypass | 2633 | 4 | 15.5 | 60 | 7 to 22 | 190 | 3.5 |
| foothill | arterial | 1501 | 2 | 7.5 | 50 | 14 to 22 | 180 | 2.9 |
| riverside | arterial | 3397 | 2 | 7.5 | 50 | 6 to 20 | 95 | 4.3 |
| pass | pass | 6257 | 2 | 7.0 | 40 | 14 to 238 | 16 | 8.2 |
| old_lane | old_lane | 665 | 2 | 6.0 | 30 | 19 to 55 | 30 | 6.1 |
| lookout_drive | street | 78 | 2 | 6.0 | 30 | 237 to 238 | straight | 0.0 |
| west_street | main | 685 | 2 | 7.0 | 40 | 7 to 14 | straight | 1.2 |
| east_street | main | 657 | 2 | 7.0 | 40 | 7 to 14 | straight | 1.2 |
| station_avenue | main | 428 | 2 | 7.0 | 40 | 6 to 9 | straight | 1.2 |
| station_street | main | 618 | 2 | 7.0 | 40 | 9 to 10 | straight | 0.0 |
| upper_street | main | 607 | 2 | 7.0 | 40 | 11 to 12 | 250 | 0.1 |
| shrine_approach | main | 153 | 2 | 7.0 | 40 | 12 to 14 | straight | 1.2 |
| middle_street | street | 624 | 2 | 6.0 | 30 | 8 to 8 | straight | 0.0 |
| south_street | street | 644 | 2 | 6.0 | 30 | 7 to 7 | straight | 0.2 |
| street_west | street | 184 | 2 | 6.0 | 30 | 7 to 9 | straight | 1.2 |
| market_street | street | 182 | 2 | 6.0 | 30 | 7 to 10 | straight | 1.2 |
| north_street | street | 157 | 2 | 6.0 | 30 | 12 to 14 | straight | 1.2 |
| temple_lane | street | 628 | 2 | 6.0 | 30 | 13 to 13 | 25 | 0.2 |
| alley_west | alley | 185 | 1 | 4.0 | 30 | 7 to 9 | straight | 1.2 |
| alley_east | alley | 97 | 1 | 4.0 | 30 | 8 to 10 | straight | 1.2 |
| yard_drive | street | 121 | 2 | 6.0 | 30 | 7 to 7 | straight | 1.0 |

## Races

| Route | Kind | Length | Way |
|---|---|---|---|
| `town_circuit` | circuit | 2.2 km | bypass, east street, level crossing, upper street, west street, level crossing |
| `ring_circuit` | circuit | 4.1 km | bypass and foothill road, the fast one |
| `pass_run` | point to point | 6.2 km | from the shrine junction over the summit down to the bypass |
| `river_sprint` | point to point | 3.3 km | riverside road, west to east |

Gates cover the whole carriageway, so a race needs the road closed to traffic.

## Design rules

Radius, transition length, superelevation, gradient, vertical curves and cross slope follow the Japanese Road
Structure Ordinance (articles 15, 16, 18, 20, 22, 24; law 345CO0000000320, read on laws.e-gov.go.jp). Curves on the
pass use the values for 40, 30 or 20 km/h, whichever their radius allows. Gradients use the exceptional column.

Our own judgement, not a rule: kerb radii, extra width in tight curves, roundings, share of superelevation, deck
thickness, clearance over the railway (5.5 m), distances between roads, all positions and heights.

The vertical radii are kept by the centre line of the finished surface, also next to junctions, where a road leaves the
junction plane only after its vertical curve has ended (test: "the baked surface keeps the vertical radius"). Away
from the centre line the change from junction plane to crown and superelevation adds its own bend. The reviewer measured
about 366 m over a length of 4 m on the outer lanes of the bypass (rule 1000 for sags, 1400 for crests; inner lanes keep
989 m), a short bend of about 0.1 g at the speed limit. In the middle of a lane the smallest radius is 832 m on
the foothill road and 602 m on the riverside road (rule 800 and 700), and 373 m on the pass (rule 450).

Known deviations: the short transitions on temple lane (allowed in towns by article 18), and level crossings and
junctions have no turning lanes.

## Junction rules

| Control | Who goes first |
|---|---|
| Signal | green phase of the arm group (opposite arms share one), then straight and left before right |
| Priority | main road, then side road; right turns wait |
| Equal | the vehicle from the left |
| Level crossing | the train |

## Render the plan again

`tools/world/render_district.sh`
