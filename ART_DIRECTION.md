# Art direction

Contemporary regional Japan at the hours when people drive for themselves: late evening, night, first light. Ordinary
places are shown with care. State: rules only; the hero car is in work, no environment asset exists.

## Principles

1. **Used, not ruined.** Patched asphalt, sun-bleached shutters, clean cars. Dirt has a cause.
2. **Light comes from things.** Street lamps, signals, shop fronts, vending machines, brake lamps. No fill light without a source.
3. **Shape before detail.** A car or district is recognised as a black silhouette.
4. **Density at eye level.** Detail goes to what a driver sees from 1.1 m, not to roofs.
5. **Signs are correct.** Real Japanese grammar, invented names, no decorative nonsense.

## Colour

| Use | Colour | Rule |
|---|---|---|
| Night base | indigo `#0F1C36` | Shadows go blue, never pure black |
| Old street light | sodium `#FFC24B` | Residential and harbour roads |
| New street light | neutral white, 4000 to 5000 K | Expressways and centres |
| Signal red | `#FF5A4B` | Brake lamps, rev limit, warnings; never decoration |
| Route green | `#45D194` | Expressway signs, confirmation |

The interface uses the same five colours. Red means limit or fault everywhere.

## Vehicles

* Each fictional maker has fixed proportions, a lamp signature and one engineering habit; see the data in `src/vehicles/Manufacturers.luau`.
* References teach proportion and period. No part of a real design, badge or name is copied.
* Highlights must run without breaks under a striped light. Shut lines are geometry on near parts.
* Limits: 20 000 triangles per mesh part, materials from `ARCHITECTURE.md` section 6.

## Districts (planned)

| District | Recognised by | Driving character |
|---|---|---|
| Harbour | cranes, warehouses, salt haze, sodium light | wide, polished concrete, low grip when wet |
| Old town | shutters, poles and wires, narrow plots | tight, blind corners, low speed |
| Expressway | sound walls, portals, joints in the deck | constant speed, slipstream |
| Mountain pass | cedar, retaining walls, mirrors, leaves | camber, elevation, ice in the shade |
| Rural coast | rice fields, level crossings, sea wall | open sight, crosswind |

## Reject an asset when

* it needs its name label to be understood,
* it repeats within one line of sight,
* it carries a real brand, plate or person,
* its light has no source,
* a placeholder is presented as finished.

Renders are reviewed at full size in day, night and wet light by the Visual Inspector, not by their author.
