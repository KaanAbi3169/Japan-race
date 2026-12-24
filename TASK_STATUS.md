# Task status

<!-- Generated from studio/tasks.json by tools/studio/tasks.py. Do not edit. -->

0 of 86 tasks accepted. Only accepted tasks count as progress: accepted means evidence exists and a role other than the owner confirmed it.

## Next up

1. **T-02-05** Engine, gearbox and differential calibration (Drivetrain Engineer; unlocks 22)
2. **T-01-03** Versioned profile schema and migration (Persistence & Database Engineer; unlocks 21)
3. **T-02-03** Tire model review and sweep (Tire Physics Specialist; unlocks 21)
4. **T-02-02** Independent physics test suite (Vehicle Physics QA Engineer; unlocks 0)
5. **T-04-02** Design sheets for manufacturers and hero car (Automotive Design Director; unlocks 0)
6. **T-03-06** Inspection, repair and replacement (Repair System Architect; unlocks 22)
7. **T-00-09** Security and permission baseline (Security & Compliance Engineer; unlocks 0)
8. **T-02-04** Suspension model separated and verified (Suspension Engineer; unlocks 0)
9. **T-02-06** Aero, brakes and assists verification (Braking & Driving Assists Engineer; unlocks 0)
10. **T-02-13** Physics performance benchmark (Performance Engineer; unlocks 0)
11. **T-01-06** Localisation base with German, English, Japanese (Accessibility & Localization Engineer; unlocks 0)

## Waiting for independent review

* **T-00-01** Pinned toolchain and one-command check (Automated Testing Engineer)
* **T-00-02** Architecture contract (Architecture Reviewer)
* **T-00-03** Agent registry with generator and drift check (Independent Quality Auditor)
* **T-00-04** Task graph, validation and ready queue (Independent Quality Auditor)
* **T-00-05** REDLINE Development Center dashboard (UI/UX Director)
* **T-00-06** CI workflow on GitHub (GitHub & Repository Manager)
* **T-00-07** Dry-run capable publish workflow (Security & Compliance Engineer)
* **T-01-01** Core runtime: signals, scheduler, services, logging, random (Architecture Reviewer)
* **T-01-02** Shared units and types (Architecture Reviewer)
* **T-02-01** Vehicle physics core (Physics Mathematics Reviewer)
* **T-02-08** Virtual proving ground (Vehicle Physics QA Engineer)
* **T-03-01** Impact, component and wear model (Collision QA Specialist)

## In progress

* **T-01-04** Network protocol validation helpers (Multiplayer Architect)
* **T-01-05** Roblox boot path and service adapters (Integration Manager)
* **T-02-09** Vehicle controller and proving ground in Roblox (Integration Manager)
* **T-04-01** Vehicle data schema and catalog of fictional cars (Vehicle Dynamics Engineer)
* **T-04-03** Hero car exterior model (Exterior Modeling Agent)
* **T-04-06** Reproducible Blender export to chunked mesh modules (Blender Automation Engineer)
* **T-04-09** Tuning parts with real physics inputs (Vehicle Customization Designer)

## Blocked

* **T-00-08** Create Roblox staging experience, API key and GitHub environments (Roblox Publishing Engineer): Owner action: the stored key lacks universe:publish and no place id is set. Steps in DEPLOYMENT.md, sections 1 to 3

## Quality gates

| Gate | Question | Accepted tasks | State |
|---|---|---|---|
| 1 Car | A hero car that convinces from outside, inside and in data. | 0 of 5 | open |
| 2 Physics | Handling proven by independent tests and a measured Studio session. | 0 of 7 | open |
| 3 Damage | Crashes are deterministic, bounded and repairable. | 0 of 4 | open |
| 4 World | A connected district that streams at top speed. | 0 of 5 | open |
| 5 Living world | Traffic and people run for a simulated day without jams. | 0 of 3 | open |
| 6 Police | Pursuit based on perception, always escapable. | 0 of 1 | open |
| 7 Multiplayer | Smooth, server-decided and resistant to duplication. | 0 of 3 | open |
| 8 Gameplay loop | Drive, earn, repair and tune is fun for newcomers. | 0 of 3 | open |
| 9 Story | First chapter playable and consistent, free of charge. | 0 of 2 | open |
| 10 Release | Audited candidate with rehearsed rollback. | 0 of 3 | open |

## Phase 0: Infrastructure (0 of 9 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-00-01 Pinned toolchain and one-command check | in review | Build & DevOps Engineer | Automated Testing Engineer | - |
| T-00-02 Architecture contract | in review | Chief Software Architect | Architecture Reviewer | - |
| T-00-03 Agent registry with generator and drift check | in review | Development Coordinator | Independent Quality Auditor | - |
| T-00-04 Task graph, validation and ready queue | in review | Development Coordinator | Independent Quality Auditor | T-00-03 |
| T-00-05 REDLINE Development Center dashboard | in review | Development Coordinator | UI/UX Director | T-00-03, T-00-04 |
| T-00-06 CI workflow on GitHub | in review | Build & DevOps Engineer | GitHub & Repository Manager | T-00-01 |
| T-00-07 Dry-run capable publish workflow | in review | Roblox Publishing Engineer | Security & Compliance Engineer | T-00-06 |
| T-00-08 Create Roblox staging experience, API key and GitHub environments | blocked | Roblox Publishing Engineer | Security & Compliance Engineer | T-00-07 |
| T-00-09 Security and permission baseline | ready | Security & Compliance Engineer | Independent Quality Auditor | T-00-06 |

## Phase 1: Core (0 of 6 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-01-01 Core runtime: signals, scheduler, services, logging, random | in review | Chief Software Architect | Architecture Reviewer | T-00-02 |
| T-01-02 Shared units and types | in review | Chief Software Architect | Architecture Reviewer | T-00-02 |
| T-01-03 Versioned profile schema and migration | ready | Persistence & Database Engineer | Multiplayer QA Engineer | T-01-01 |
| T-01-04 Network protocol validation helpers | in progress | Multiplayer Architect | Multiplayer QA Engineer | T-01-01 |
| T-01-05 Roblox boot path and service adapters | in progress | Integration Manager | Architecture Reviewer | T-01-01, T-01-02 |
| T-01-06 Localisation base with German, English, Japanese | ready | Accessibility & Localization Engineer | Player Experience Reviewer | T-01-01 |

## Phase 2: Vehicle physics and test centre (0 of 13 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-02-01 Vehicle physics core | in review | Vehicle Dynamics Engineer | Physics Mathematics Reviewer | T-00-02, T-01-02 |
| T-02-02 Independent physics test suite | ready | Vehicle Physics QA Engineer | Automated Testing Engineer | T-02-01 |
| T-02-03 Tire model review and sweep | ready | Tire Physics Specialist | Tire Model QA Specialist | T-02-01 |
| T-02-04 Suspension model separated and verified | ready | Suspension Engineer | Suspension QA Specialist | T-02-01 |
| T-02-05 Engine, gearbox and differential calibration | ready | Drivetrain Engineer | Automotive Accuracy Reviewer | T-02-01 |
| T-02-06 Aero, brakes and assists verification | ready | Braking & Driving Assists Engineer | Physics Mathematics Reviewer | T-02-01 |
| T-02-07 Thermal model for coolant, oil and gearbox | planned | Thermal Simulation Engineer | Physics Mathematics Reviewer | T-02-05 |
| T-02-08 Virtual proving ground | in review | Vehicle Dynamics Engineer | Vehicle Physics QA Engineer | T-02-01 |
| T-02-09 Vehicle controller and proving ground in Roblox | in progress | Integration Manager | Vehicle Physics QA Engineer | T-01-05, T-02-01 |
| T-02-10 Telemetry view and in-game test centre UI | planned | HUD & Telemetry Engineer | Player Experience Reviewer | T-02-09 |
| T-02-11 Input curves for touch, pad and keyboard | planned | Input Systems Engineer | Player Experience Reviewer | T-02-09 |
| T-02-12 First Studio session with measured baseline | planned | Vehicle Physics QA Engineer | Independent Quality Auditor | T-02-09 |
| T-02-13 Physics performance benchmark | ready | Performance Engineer | Independent Quality Auditor | T-02-01 |

## Phase 3: Damage (0 of 8 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-03-01 Impact, component and wear model | in review | Collision Physics Engineer | Collision QA Specialist | T-02-01 |
| T-03-02 Collision adapter for Roblox contacts | planned | Collision Physics Engineer | Collision QA Specialist | T-02-09, T-03-01 |
| T-03-03 Deterministic body deformation | planned | Body Deformation Engineer | Collision QA Specialist | T-03-01, T-04-03 |
| T-03-04 Detachable parts, glass, sparks and debris | planned | Destruction & Debris Specialist | Collision QA Specialist | T-03-02, T-04-03 |
| T-03-05 Long-term wear and maintenance | planned | Vehicle Reliability Engineer | Vehicle Physics QA Engineer | T-03-01, T-02-07 |
| T-03-06 Inspection, repair and replacement | ready | Repair System Architect | World & Gameplay QA Engineer | T-03-01 |
| T-03-07 Damage codec and late-join sync | planned | Damage Synchronization Engineer | Multiplayer QA Engineer | T-01-04, T-03-01 |
| T-03-08 Crash matrix from 5 to 250 km/h | planned | Collision QA Specialist | Vehicle Physics QA Engineer | T-03-02, T-03-03 |

## Phase 4: Vehicle production (0 of 11 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-04-01 Vehicle data schema and catalog of fictional cars | in progress | Vehicle Dynamics Engineer | Automotive Accuracy Reviewer | T-02-01 |
| T-04-02 Design sheets for manufacturers and hero car | ready | Automotive Design Director | Creative Director | - |
| T-04-03 Hero car exterior model | in progress | Exterior Modeling Agent | Asset Topology Inspector | - |
| T-04-04 Hero car interior and cockpit view | planned | Interior Modeling Agent | Visual Inspector | T-04-03 |
| T-04-05 Hero car mechanical parts and wheels | planned | Mechanical Modeling Agent | Automotive Accuracy Reviewer | T-04-03 |
| T-04-06 Reproducible Blender export to chunked mesh modules | in progress | Blender Automation Engineer | Asset Topology Inspector | T-00-02 |
| T-04-07 Paint, rubber, glass and light materials | planned | Texture & Material Artist | Visual Inspector | T-04-03 |
| T-04-08 Asset validator and manifests | planned | Asset Validation Engineer | Independent Quality Auditor | T-04-06 |
| T-04-09 Tuning parts with real physics inputs | in progress | Vehicle Customization Designer | Automotive Accuracy Reviewer | T-04-01 |
| T-04-10 Engine and tire sound from telemetry | planned | Automotive Audio Specialist | Automotive Accuracy Reviewer | T-02-09, T-04-01 |
| T-04-11 Vehicle production line for the first five cars | planned | Automotive Design Director | Visual Inspector | T-04-03, T-04-06, T-04-08 |

## Phase 5: First district (0 of 6 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-05-01 District concept and road graph | planned | Road Network Engineer | Map Connectivity Inspector | T-02-09 |
| T-05-02 Modular building and street kit | planned | Urban Architecture Designer | Visual Inspector | T-04-08, T-05-01 |
| T-05-03 Terrain and landscape around the district | planned | Terrain & Landscape Engineer | Map Connectivity Inspector | T-05-01 |
| T-05-04 Day, night and weather with grip effect | planned | Weather & Atmosphere Engineer | World & Gameplay QA Engineer | T-05-01, T-02-03 |
| T-05-05 Streaming at top speed | planned | World Streaming Engineer | Map Connectivity Inspector | T-05-01 |
| T-05-06 District lighting and ambience | planned | Lighting Artist | Visual Inspector | T-05-02, T-05-04 |

## Phase 6: Living world and police (0 of 6 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-06-01 World clock, population budget and simulation tiers | planned | World Simulation Architect | World & Gameplay QA Engineer | T-05-01 |
| T-06-02 Navigation for road and sidewalk | planned | Navigation & Pathfinding Engineer | Map Connectivity Inspector | T-05-01 |
| T-06-03 Traffic with signals and junction rules | planned | Traffic AI Engineer | Traffic QA Specialist | T-06-01, T-06-02 |
| T-06-04 Pedestrians and crowds | planned | Pedestrian AI Engineer | NPC Behavior Reviewer | T-06-01, T-06-02 |
| T-06-05 Police perception, search and pursuit | planned | Police & Emergency AI Engineer | NPC Behavior Reviewer | T-06-02, T-06-03 |
| T-06-06 Named locals and reputation | planned | NPC Social Simulation Designer | NPC Behavior Reviewer | T-06-01 |

## Phase 7: Vertical slice (0 of 5 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-07-01 Race loop with checkpoints, result and reward | planned | Racing Mode Designer | World & Gameplay QA Engineer | T-02-12, T-05-01 |
| T-07-02 Racing opponents using the same physics | planned | Racing AI Engineer | NPC Behavior Reviewer | T-06-02, T-02-05 |
| T-07-03 Workshop loop: earn, repair, tune, drive | planned | Gameplay Systems Designer | Player Experience Reviewer | T-03-06, T-04-09, T-07-01 |
| T-07-04 Persistent profile in the slice | planned | Persistence & Database Engineer | Multiplayer QA Engineer | T-01-03, T-07-01 |
| T-07-05 Vertical slice playtest and verdict | planned | Game Director | Player Experience Reviewer | T-03-08, T-05-06, T-06-05, T-07-02, T-07-03, T-07-04 |

## Phase 8: Multiplayer (0 of 4 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-08-01 Vehicle state replication | planned | Network Replication Engineer | Multiplayer QA Engineer | T-07-05, T-01-04 |
| T-08-02 Server plausibility and anti-cheat | planned | Anti-Cheat Engineer | Multiplayer QA Engineer | T-08-01 |
| T-08-03 Evaluation of server authority mode | planned | Multiplayer Architect | Architecture Reviewer | T-08-01 |
| T-08-04 Matchmaking, parties and rejoin | planned | Matchmaking Engineer | Multiplayer QA Engineer | T-08-01 |

## Phase 9: Economy and monetisation (0 of 3 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-09-01 Ledger economy with balanced prices | planned | Economy Designer | Economy Balance Reviewer | T-07-03 |
| T-09-02 Trading, garage and property | planned | Economy Designer | Economy Balance Reviewer | T-09-01, T-08-01 |
| T-09-03 Receipts and optional purchases | planned | Monetization Engineer | Monetization Auditor | T-07-04, T-09-01 |

## Phase 10: UI and platforms (0 of 4 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-10-01 Complete menu, map and onboarding | planned | UI/UX Director | Player Experience Reviewer | T-07-05 |
| T-10-02 Phone and tablet tiers | planned | Mobile Optimization Engineer | Mobile Device QA Specialist | T-07-05 |
| T-10-03 Console and gamepad completion | planned | Console Compatibility Engineer | Console QA Specialist | T-10-01 |
| T-10-04 Accessibility and full localisation | planned | Accessibility & Localization Engineer | Player Experience Reviewer | T-10-01 |

## Phase 11: Map expansion (0 of 2 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-11-01 Mountain pass and expressway regions | planned | Road Network Engineer | Map Connectivity Inspector | T-07-05, T-05-05 |
| T-11-02 Port and rural regions | planned | Environment Art Director | Visual Inspector | T-11-01 |

## Phase 12: Story (0 of 3 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-12-01 Mission framework | planned | Mission Framework Engineer | World & Gameplay QA Engineer | T-07-01 |
| T-12-02 Career story, chapter one | planned | Narrative Director | Story Consistency Reviewer | T-12-01, T-06-06 |
| T-12-03 Remaining chapters, cinematics and voices | planned | Cinematic & Animation Director | Animation QA Specialist | T-12-02, T-11-02 |

## Phase 13: Optimisation and audit (0 of 3 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-13-01 Optimisation pass against budgets | planned | Performance Engineer | Independent Quality Auditor | T-10-02, T-11-02, T-12-03 |
| T-13-02 Security, licence and policy audit | planned | Security & Compliance Engineer | Independent Quality Auditor | T-09-03, T-08-02 |
| T-13-03 Full regression and long-run test | planned | Automated Testing Engineer | Independent Quality Auditor | T-13-01, T-13-02 |

## Phase 14: Beta and release (0 of 3 accepted)

| Task | Status | Owner | Reviewer | Depends on |
|---|---|---|---|---|
| T-14-01 Closed beta with real players | planned | Game Director | Player Experience Reviewer | T-13-03, T-00-08 |
| T-14-02 Release candidate and rollback rehearsal | planned | Roblox Publishing Engineer | Final Release Inspector | T-14-01 |
| T-14-03 Production release | planned | Executive Producer | Final Release Inspector | T-14-02 |
