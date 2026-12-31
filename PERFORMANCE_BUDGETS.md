# Performance budgets

Targets are decisions. The column "Measured" stays empty until a run with device, build and date exists. Offline
simulation cost is not a device measurement and must be labelled as such.

## Client frame, driving in the district with 8 cars

| Item | Baseline phone or tablet | Desktop | Measured |
|---|---|---|---|
| Frame rate, median | 30 fps, 60 where possible | 60 fps | not measured |
| Slow frames, 99th percentile | 50 ms | 25 ms | not measured |
| Own vehicle physics | 2.0 ms | 1.0 ms | not measured |
| Remote cars, all | 1.0 ms | 1.0 ms | not measured |
| Living world | 2.0 ms | 2.0 ms | not measured |
| Interface | 0.5 ms | 0.5 ms | not measured |
| Damage, average | 0.3 ms | 0.3 ms | not measured |
| Client memory | below 1.0 GB | below 2.5 GB | not measured |
| Draw calls | 400 | 1200 | not measured |

## Server and network, 30 players

| Item | Target | Measured |
|---|---|---|
| Server frame work | 10 ms | not measured |
| Upload per driver | 8 kB per s | not measured |
| Download per client | 40 kB per s | not measured |
| Impact message | see the codec in `DAMAGE_SPECIFICATION.md` | not measured in Roblox |
| Profile saves | one per player every 2 to 5 min and on leave | not measured |

## Content

| Item | Limit | Source |
|---|---|---|
| Mesh part | 20 000 triangles | Roblox limit |
| Hero car, highest detail | 120 000 triangles | target |
| Other cars, middle and low detail | 25 000 and 4 000 triangles | target |
| Civilian or police vehicle, with tires; mesh data per kind | 1 500 triangles, 40 KiB, 17 parts | `tests/world_traffic_meshes.spec.luau` (up to 1 128 mesh triangles plus four engine cylinders) |
| Place file | 100 MB | Roblox limit |
| Data store value | 4 194 304 bytes per key | Roblox limit |

`EditableMesh` has strict client memory budgets according to the Roblox documentation. Its use for several cars at once has to
be proven in Studio; the fallback is an uploaded mesh.

## Method

1. Baseline devices are chosen by the owner and named here: **open**.
2. Studio's device emulator does not represent memory. Only physical devices fill the "Measured" column.
3. Five runs of the same route, report median and spread.
4. A regression above 10 percent needs a cause before merge.
5. Overrun order: remove, reduce rate, reduce distance, optimise.
