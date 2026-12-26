# World simulation

State: **planned**. Nothing on this page is implemented except the pure helpers in `src/core` it will use (scheduler,
random numbers, spatial hash) and the proving ground layout. Numbers are design targets until measured.

## Principle

The city has a fixed computing budget. More demand lowers detail far away, never the frame rate near the player.

## Tiers

| Tier | Where | Simulated | Update |
|---|---|---|---|
| 0 Statistical | rest of the map | flows per road and hour, no individuals | every 10 s |
| 1 Abstract | same region | individuals on graph edges with destination | 1 per s |
| 2 Local | up to about 300 m | lane position, signals, gaps, sidewalk paths | 5 to 10 per s |
| 3 Full | up to about 80 m | body, animation, perception, physical car if touched | every frame |

Moving between tiers keeps identity, destination and vehicle. Nobody appears or disappears within the player's view.

## Ownership

* The server owns clock, weather, tiers 0 and 1, signals, named locals and every event with consequences.
* Clients render tier 2 and 3 agents from compact state. Pure decoration is client-only and has no effect on play.
* One seed per server makes a run reproducible in tests.

## Clock and weather

One game day lasts 48 real minutes by default. Weather is a server state with rain rate, water depth, wind and temperature.
Water depth is written to `Types.Environment`; the road shows the same value that the tire uses.

## People

* Schedule: home, work or school, errands, leisure; shifted by weekday and weather.
* Perception: sight cone, hearing, blocked by buildings. Reaction takes 0.6 to 1.5 s.
* Every pedestrian can evade. If evasion is impossible, the agent is removed from the danger area before contact.
* Named locals add relationships and memory: witnessed act, source, age, weight. No witness means no opinion.

## Traffic

Left-hand traffic on a lane graph. Car following and lane changes use documented models with units. Vehicles are kinematic
on their lane until touched, then become physical for as long as needed. Blocked roads change route costs, so queues dissolve.

## Budget targets

Server: 3 ms per frame for the living world. Client: 2 ms on the baseline phone. Population at tier 3: 24 on phones, 60 on
desktop. See `PERFORMANCE_BUDGETS.md` for how they are measured.

## Tests before acceptance

* 24 simulated hours without a stuck vehicle for more than 5 minutes.
* The same seed gives the same state.
* Doubling requested population does not raise cost by more than 10 percent.
* Person count is conserved through all tier changes.
