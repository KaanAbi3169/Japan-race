# Agent registry

<!-- Generated from studio/agents.json by tools/studio/generate_agents.py. Do not edit. -->

100 roles. A role is a job description, not a running process: which agents really ran is recorded in `studio/events.jsonl`.

* `owner` changes the listed paths. The most specific path wins when patterns nest.
* `qa` writes tests only and is read-only on source.
* `reviewer` owns nothing, has no editing tools and returns a verdict.

## A Studio

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-001 | [Executive Producer](.claude/agents/executive-producer.md) | owner | `MASTER_PLAN.md` | - | RJ-099 |
| RJ-002 | [Game Director](.claude/agents/game-director.md) | owner | `GAME_DESIGN.md` | RJ-001 | RJ-099 |
| RJ-003 | [Technical Director](.claude/agents/technical-director.md) | owner | `docs/tech-decisions/**` | RJ-001 | RJ-092 |
| RJ-004 | [Creative Director](.claude/agents/creative-director.md) | owner | `ART_DIRECTION.md` | RJ-002 | RJ-081 |
| RJ-005 | [Chief Software Architect](.claude/agents/chief-software-architect.md) | owner | `ARCHITECTURE.md`<br>`src/shared/**`<br>`src/physics/Types.luau`<br>`default.project.json`<br>`.luaurc`<br>`src/core/**` | RJ-003 | RJ-092 |
| RJ-006 | [Development Coordinator](.claude/agents/development-coordinator.md) | owner | `studio/**`<br>`dashboard/**`<br>`tools/studio/**`<br>`AGENT_REGISTRY.md`<br>`TASK_STATUS.md`<br>`KNOWN_ISSUES.md`<br>`CHANGELOG.md`<br>`.claude/agents/**` | RJ-001 | RJ-080 |
| RJ-007 | [Research & Innovation Agent](.claude/agents/research-innovation-agent.md) | owner | `docs/research/**` | RJ-003 | RJ-080 |
| RJ-008 | [Integration Manager](.claude/agents/integration-manager.md) | owner | `docs/integration/**`<br>`src/client/Main.client.luau`<br>`src/server/Main.server.luau`<br>`src/server/**`<br>`src/client/**`<br>`src/roblox/**` | RJ-005, RJ-006 | RJ-092 |

## B Vehicle physics

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-009 | [Vehicle Dynamics Engineer](.claude/agents/vehicle-dynamics-engineer.md) | owner | `src/physics/Vehicle.luau`<br>`src/physics/Mathx.luau`<br>`src/vehicles/**` | RJ-005 | RJ-074, RJ-083 |
| RJ-010 | [Tire Physics Specialist](.claude/agents/tire-physics-specialist.md) | owner | `src/physics/Tire.luau`<br>`src/physics/Surfaces.luau` | RJ-005 | RJ-083, RJ-085 |
| RJ-011 | [Suspension Engineer](.claude/agents/suspension-engineer.md) | owner | `src/physics/Suspension.luau` | RJ-009 | RJ-084 |
| RJ-012 | [Drivetrain Engineer](.claude/agents/drivetrain-engineer.md) | owner | `src/physics/Drivetrain.luau` | RJ-009, RJ-010 | RJ-074, RJ-083 |
| RJ-013 | [Engine Simulation Engineer](.claude/agents/engine-simulation-engineer.md) | owner | `src/physics/Engine.luau` | RJ-005 | RJ-082, RJ-083 |
| RJ-014 | [Transmission Engineer](.claude/agents/transmission-engineer.md) | owner | `src/physics/Transmission.luau` | RJ-012, RJ-013 | RJ-074 |
| RJ-015 | [Aerodynamics Engineer](.claude/agents/aerodynamics-engineer.md) | owner | `src/physics/Aero.luau` | RJ-009 | RJ-083 |
| RJ-016 | [Braking & Driving Assists Engineer](.claude/agents/braking-driving-assists-engineer.md) | owner | `src/physics/Assists.luau`<br>`src/physics/Brakes.luau` | RJ-010, RJ-013 | RJ-074, RJ-083 |

## C Damage

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-017 | [Collision Physics Engineer](.claude/agents/collision-physics-engineer.md) | owner | `src/damage/Impact.luau`<br>`src/roblox/CollisionAdapter.luau`<br>`src/damage/**` | RJ-005, RJ-009 | RJ-086 |
| RJ-018 | [Body Deformation Engineer](.claude/agents/body-deformation-engineer.md) | owner | `src/damage/Deformation.luau`<br>`src/client/vehicle/DeformationView.luau` | RJ-017 | RJ-086 |
| RJ-019 | [Mechanical Damage Engineer](.claude/agents/mechanical-damage-engineer.md) | owner | `src/damage/Components.luau` | RJ-017 | RJ-086 |
| RJ-020 | [Destruction & Debris Specialist](.claude/agents/destruction-debris-specialist.md) | owner | `src/client/effects/Debris.luau`<br>`src/world/Breakables.luau` | RJ-017 | RJ-086 |
| RJ-021 | [Vehicle Reliability Engineer](.claude/agents/vehicle-reliability-engineer.md) | owner | `src/damage/Wear.luau` | RJ-019 | RJ-074 |
| RJ-022 | [Thermal Simulation Engineer](.claude/agents/thermal-simulation-engineer.md) | owner | `src/physics/Thermal.luau` | RJ-013, RJ-016 | RJ-074, RJ-083 |
| RJ-023 | [Repair System Architect](.claude/agents/repair-system-architect.md) | owner | `src/damage/Repair.luau`<br>`src/server/workshop/**` | RJ-019, RJ-021 | RJ-075 |
| RJ-024 | [Damage Synchronization Engineer](.claude/agents/damage-synchronization-engineer.md) | owner | `src/network/DamageCodec.luau`<br>`src/server/vehicle/DamageService.luau` | RJ-017, RJ-018, RJ-019 | RJ-076 |

## D Vehicles and 3D

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-025 | [Automotive Design Director](.claude/agents/automotive-design-director.md) | owner | `docs/vehicle-design/**` | RJ-004 | RJ-082 |
| RJ-026 | [Exterior Modeling Agent](.claude/agents/exterior-modeling-agent.md) | owner | `assets/source/vehicles/exterior/**` | RJ-025 | RJ-087 |
| RJ-027 | [Interior Modeling Agent](.claude/agents/interior-modeling-agent.md) | owner | `assets/source/vehicles/interior/**` | RJ-025 | RJ-087 |
| RJ-028 | [Mechanical Modeling Agent](.claude/agents/mechanical-modeling-agent.md) | owner | `assets/source/vehicles/mechanical/**` | RJ-025 | RJ-082, RJ-087 |
| RJ-029 | [Blender Automation Engineer](.claude/agents/blender-automation-engineer.md) | owner | `tools/blender/**`<br>`src/roblox/meshes/**`<br>`assets/exported/**` | RJ-005, RJ-025 | RJ-087 |
| RJ-030 | [Texture & Material Artist](.claude/agents/texture-material-artist.md) | owner | `assets/source/materials/**`<br>`src/roblox/Materials.luau` | RJ-004, RJ-029 | RJ-081 |
| RJ-031 | [Vehicle Customization Designer](.claude/agents/vehicle-customization-designer.md) | owner | `src/vehicles/parts/**`<br>`src/vehicles/Build.luau` | RJ-025, RJ-009 | RJ-082 |
| RJ-032 | [Asset Validation Engineer](.claude/agents/asset-validation-engineer.md) | owner | `tools/assets/**`<br>`assets/manifests/**`<br>`ASSET_LICENSES.md` | RJ-029 | RJ-080 |

## E Graphics and world

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-033 | [Rendering Engineer](.claude/agents/rendering-engineer.md) | owner | `src/client/rendering/**` | RJ-003 | RJ-081 |
| RJ-034 | [Lighting Artist](.claude/agents/lighting-artist.md) | owner | `src/client/lighting/**` | RJ-033, RJ-004 | RJ-081 |
| RJ-035 | [Environment Art Director](.claude/agents/environment-art-director.md) | owner | `docs/world-design/**` | RJ-004 | RJ-081 |
| RJ-036 | [Urban Architecture Designer](.claude/agents/urban-architecture-designer.md) | owner | `assets/source/buildings/**`<br>`src/world/buildings/**` | RJ-035 | RJ-081 |
| RJ-037 | [Road Network Engineer](.claude/agents/road-network-engineer.md) | owner | `src/world/roads/**` | RJ-035 | RJ-091 |
| RJ-038 | [Terrain & Landscape Engineer](.claude/agents/terrain-landscape-engineer.md) | owner | `src/world/terrain/**`<br>`assets/source/nature/**` | RJ-037 | RJ-081 |
| RJ-039 | [Weather & Atmosphere Engineer](.claude/agents/weather-atmosphere-engineer.md) | owner | `src/world/Weather.luau`<br>`src/client/weather/**` | RJ-033, RJ-010 | RJ-075 |
| RJ-040 | [World Streaming Engineer](.claude/agents/world-streaming-engineer.md) | owner | `src/world/streaming/**`<br>`src/client/streaming/**` | RJ-033, RJ-037 | RJ-091 |

## F Living world

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-041 | [World Simulation Architect](.claude/agents/world-simulation-architect.md) | owner | `src/world/simulation/**`<br>`WORLD_SIMULATION.md`<br>`src/world/**` | RJ-005 | RJ-075 |
| RJ-042 | [Pedestrian AI Engineer](.claude/agents/pedestrian-ai-engineer.md) | owner | `src/world/pedestrians/**` | RJ-041, RJ-045 | RJ-088 |
| RJ-043 | [Crowd Simulation Engineer](.claude/agents/crowd-simulation-engineer.md) | owner | `src/world/crowds/**` | RJ-042 | RJ-089 |
| RJ-044 | [Traffic AI Engineer](.claude/agents/traffic-ai-engineer.md) | owner | `src/world/traffic/**` | RJ-041, RJ-037, RJ-045 | RJ-090 |
| RJ-045 | [Navigation & Pathfinding Engineer](.claude/agents/navigation-pathfinding-engineer.md) | owner | `src/world/navigation/**` | RJ-037 | RJ-091 |
| RJ-046 | [Racing AI Engineer](.claude/agents/racing-ai-engineer.md) | owner | `src/world/racing_ai/**` | RJ-009, RJ-045 | RJ-088 |
| RJ-047 | [Police & Emergency AI Engineer](.claude/agents/police-emergency-ai-engineer.md) | owner | `src/world/emergency/**`<br>`POLICE_SYSTEM.md` | RJ-044, RJ-045 | RJ-088 |
| RJ-048 | [NPC Social Simulation Designer](.claude/agents/npc-social-simulation-designer.md) | owner | `src/world/social/**` | RJ-041 | RJ-088 |

## G Gameplay, story, audio

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-049 | [Gameplay Systems Designer](.claude/agents/gameplay-systems-designer.md) | owner | `src/server/gameplay/**`<br>`data/progression/**` | RJ-002, RJ-005 | RJ-075, RJ-099 |
| RJ-050 | [Racing Mode Designer](.claude/agents/racing-mode-designer.md) | owner | `src/server/racing/**`<br>`data/events/**` | RJ-049, RJ-046 | RJ-075, RJ-099 |
| RJ-051 | [Mission Framework Engineer](.claude/agents/mission-framework-engineer.md) | owner | `src/server/missions/**`<br>`src/shared/MissionTypes.luau` | RJ-049 | RJ-075, RJ-097 |
| RJ-052 | [Narrative Director](.claude/agents/narrative-director.md) | owner | `docs/story/**`<br>`data/story/**` | RJ-002, RJ-004 | RJ-097 |
| RJ-053 | [Character & Dialogue Designer](.claude/agents/character-dialogue-designer.md) | owner | `data/dialogue/**` | RJ-052 | RJ-097 |
| RJ-054 | [Cinematic & Animation Director](.claude/agents/cinematic-animation-director.md) | owner | `src/client/cinematics/**`<br>`assets/source/animation/**` | RJ-052, RJ-033 | RJ-093 |
| RJ-055 | [Automotive Audio Specialist](.claude/agents/automotive-audio-specialist.md) | owner | `src/client/audio/vehicle/**`<br>`assets/source/audio/vehicle/**` | RJ-013, RJ-014 | RJ-082 |
| RJ-056 | [Environmental Audio Designer](.claude/agents/environmental-audio-designer.md) | owner | `src/client/audio/world/**`<br>`assets/source/audio/world/**` | RJ-041, RJ-039 | RJ-099 |

## H Online

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-057 | [Multiplayer Architect](.claude/agents/multiplayer-architect.md) | owner | `src/network/Protocol.luau`<br>`docs/multiplayer/**`<br>`src/network/**` | RJ-005 | RJ-076 |
| RJ-058 | [Network Replication Engineer](.claude/agents/network-replication-engineer.md) | owner | `src/network/VehicleCodec.luau`<br>`src/client/vehicle/RemoteVehicle.luau` | RJ-057, RJ-009 | RJ-076 |
| RJ-059 | [Persistence & Database Engineer](.claude/agents/persistence-database-engineer.md) | owner | `src/server/persistence/**`<br>`src/core/ProfileSchema.luau` | RJ-057 | RJ-076 |
| RJ-060 | [Matchmaking Engineer](.claude/agents/matchmaking-engineer.md) | owner | `src/server/matchmaking/**` | RJ-057 | RJ-076 |
| RJ-061 | [Economy Designer](.claude/agents/economy-designer.md) | owner | `src/server/economy/**`<br>`data/economy/**` | RJ-049 | RJ-096 |
| RJ-062 | [Monetization Engineer](.claude/agents/monetization-engineer.md) | owner | `src/server/monetization/**`<br>`MONETIZATION_POLICY.md` | RJ-059, RJ-061 | RJ-098 |
| RJ-063 | [Anti-Cheat Engineer](.claude/agents/anti-cheat-engineer.md) | owner | `src/server/anticheat/**`<br>`src/network/Plausibility.luau` | RJ-057, RJ-058 | RJ-076 |
| RJ-064 | [Security & Compliance Engineer](.claude/agents/security-compliance-engineer.md) | owner | `docs/security/**`<br>`src/server/security/**` | RJ-057 | RJ-080 |

## I UI and platforms

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-065 | [UI/UX Director](.claude/agents/ui-ux-director.md) | owner | `src/client/ui/**`<br>`docs/ui/**` | RJ-002, RJ-004 | RJ-081 |
| RJ-066 | [HUD & Telemetry Engineer](.claude/agents/hud-telemetry-engineer.md) | owner | `src/client/ui/hud/**` | RJ-065, RJ-009 | RJ-094 |
| RJ-067 | [Input Systems Engineer](.claude/agents/input-systems-engineer.md) | owner | `src/client/input/**` | RJ-005 | RJ-094 |
| RJ-068 | [Mobile Optimization Engineer](.claude/agents/mobile-optimization-engineer.md) | owner | `src/client/platform/Mobile.luau`<br>`benchmarks/mobile/**` | RJ-033, RJ-040 | RJ-094 |
| RJ-069 | [Console Compatibility Engineer](.claude/agents/console-compatibility-engineer.md) | owner | `src/client/platform/Console.luau` | RJ-065, RJ-067 | RJ-095 |
| RJ-070 | [Accessibility & Localization Engineer](.claude/agents/accessibility-localization-engineer.md) | owner | `src/shared/localization/**`<br>`data/locales/**` | RJ-065 | RJ-099 |
| RJ-071 | [Performance Engineer](.claude/agents/performance-engineer.md) | owner | `benchmarks/**`<br>`PERFORMANCE_BUDGETS.md` | RJ-033, RJ-005 | RJ-080 |
| RJ-072 | [Cross-Engine Portability Architect](.claude/agents/cross-engine-portability-architect.md) | owner | `PORTABILITY.md` | RJ-005 | RJ-092 |

## J Infrastructure and QA

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-073 | [Automated Testing Engineer](.claude/agents/automated-testing-engineer.md) | owner | `tests/support/**`<br>`tools/check.sh`<br>`tests/**` | RJ-005 | RJ-080 |
| RJ-074 | [Vehicle Physics QA Engineer](.claude/agents/vehicle-physics-qa-engineer.md) | qa | `tests/qa_physics_*.spec.luau`<br>`tests/qa_vehicles_*.spec.luau` | RJ-073 | RJ-080 |
| RJ-075 | [World & Gameplay QA Engineer](.claude/agents/world-gameplay-qa-engineer.md) | qa | `tests/qa_world_*.spec.luau`<br>`tests/qa_gameplay_*.spec.luau` | RJ-073 | RJ-080 |
| RJ-076 | [Multiplayer QA Engineer](.claude/agents/multiplayer-qa-engineer.md) | qa | `tests/qa_network_*.spec.luau`<br>`tests/qa_persistence_*.spec.luau` | RJ-073 | RJ-080 |
| RJ-077 | [Build & DevOps Engineer](.claude/agents/build-devops-engineer.md) | owner | `.github/workflows/ci.yml`<br>`tools/setup.sh`<br>`rokit.toml` | RJ-073 | RJ-100 |
| RJ-078 | [GitHub & Repository Manager](.claude/agents/github-repository-manager.md) | owner | `README.md`<br>`CONTRIBUTING.md`<br>`.github/ISSUE_TEMPLATE/**`<br>`.github/pull_request_template.md`<br>`.gitignore` | RJ-006 | RJ-100 |
| RJ-079 | [Roblox Publishing Engineer](.claude/agents/roblox-publishing-engineer.md) | owner | `.github/workflows/deploy.yml`<br>`DEPLOYMENT.md` | RJ-077, RJ-064 | RJ-100 |
| RJ-080 | [Independent Quality Auditor](.claude/agents/independent-quality-auditor.md) | reviewer | - | - | - |

## K Extended quality control

| Id | Role | Kind | Owned paths | Builds on | Reviewed by |
|---|---|---|---|---|---|
| RJ-081 | [Visual Inspector](.claude/agents/visual-inspector.md) | reviewer | - | - | - |
| RJ-082 | [Automotive Accuracy Reviewer](.claude/agents/automotive-accuracy-reviewer.md) | reviewer | - | - | - |
| RJ-083 | [Physics Mathematics Reviewer](.claude/agents/physics-mathematics-reviewer.md) | reviewer | - | - | - |
| RJ-084 | [Suspension QA Specialist](.claude/agents/suspension-qa-specialist.md) | reviewer | - | - | - |
| RJ-085 | [Tire Model QA Specialist](.claude/agents/tire-model-qa-specialist.md) | reviewer | - | - | - |
| RJ-086 | [Collision QA Specialist](.claude/agents/collision-qa-specialist.md) | reviewer | - | - | - |
| RJ-087 | [Asset Topology Inspector](.claude/agents/asset-topology-inspector.md) | reviewer | - | - | - |
| RJ-088 | [NPC Behavior Reviewer](.claude/agents/npc-behavior-reviewer.md) | reviewer | - | - | - |
| RJ-089 | [Crowd QA Specialist](.claude/agents/crowd-qa-specialist.md) | reviewer | - | - | - |
| RJ-090 | [Traffic QA Specialist](.claude/agents/traffic-qa-specialist.md) | reviewer | - | - | - |
| RJ-091 | [Map Connectivity Inspector](.claude/agents/map-connectivity-inspector.md) | reviewer | - | - | - |
| RJ-092 | [Architecture Reviewer](.claude/agents/architecture-reviewer.md) | reviewer | - | - | - |
| RJ-093 | [Animation QA Specialist](.claude/agents/animation-qa-specialist.md) | reviewer | - | - | - |
| RJ-094 | [Mobile Device QA Specialist](.claude/agents/mobile-device-qa-specialist.md) | reviewer | - | - | - |
| RJ-095 | [Console QA Specialist](.claude/agents/console-qa-specialist.md) | reviewer | - | - | - |
| RJ-096 | [Economy Balance Reviewer](.claude/agents/economy-balance-reviewer.md) | reviewer | - | - | - |
| RJ-097 | [Story Consistency Reviewer](.claude/agents/story-consistency-reviewer.md) | reviewer | - | - | - |
| RJ-098 | [Monetization Auditor](.claude/agents/monetization-auditor.md) | reviewer | - | - | - |
| RJ-099 | [Player Experience Reviewer](.claude/agents/player-experience-reviewer.md) | reviewer | - | - | - |
| RJ-100 | [Final Release Inspector](.claude/agents/final-release-inspector.md) | reviewer | - | - | - |

## Review coverage

| Reviewer | Reviews |
|---|---|
| Vehicle Physics QA Engineer | Vehicle Dynamics Engineer, Drivetrain Engineer, Transmission Engineer, Braking & Driving Assists Engineer, Vehicle Reliability Engineer, Thermal Simulation Engineer |
| World & Gameplay QA Engineer | Repair System Architect, Weather & Atmosphere Engineer, World Simulation Architect, Gameplay Systems Designer, Racing Mode Designer, Mission Framework Engineer |
| Multiplayer QA Engineer | Damage Synchronization Engineer, Multiplayer Architect, Network Replication Engineer, Persistence & Database Engineer, Matchmaking Engineer, Anti-Cheat Engineer |
| Independent Quality Auditor | Development Coordinator, Research & Innovation Agent, Asset Validation Engineer, Security & Compliance Engineer, Performance Engineer, Automated Testing Engineer, Vehicle Physics QA Engineer, World & Gameplay QA Engineer, Multiplayer QA Engineer |
| Visual Inspector | Creative Director, Texture & Material Artist, Rendering Engineer, Lighting Artist, Environment Art Director, Urban Architecture Designer, Terrain & Landscape Engineer, UI/UX Director |
| Automotive Accuracy Reviewer | Engine Simulation Engineer, Automotive Design Director, Mechanical Modeling Agent, Vehicle Customization Designer, Automotive Audio Specialist |
| Physics Mathematics Reviewer | Vehicle Dynamics Engineer, Tire Physics Specialist, Drivetrain Engineer, Engine Simulation Engineer, Aerodynamics Engineer, Braking & Driving Assists Engineer, Thermal Simulation Engineer |
| Suspension QA Specialist | Suspension Engineer |
| Tire Model QA Specialist | Tire Physics Specialist |
| Collision QA Specialist | Collision Physics Engineer, Body Deformation Engineer, Mechanical Damage Engineer, Destruction & Debris Specialist |
| Asset Topology Inspector | Exterior Modeling Agent, Interior Modeling Agent, Mechanical Modeling Agent, Blender Automation Engineer |
| NPC Behavior Reviewer | Pedestrian AI Engineer, Racing AI Engineer, Police & Emergency AI Engineer, NPC Social Simulation Designer |
| Crowd QA Specialist | Crowd Simulation Engineer |
| Traffic QA Specialist | Traffic AI Engineer |
| Map Connectivity Inspector | Road Network Engineer, World Streaming Engineer, Navigation & Pathfinding Engineer |
| Architecture Reviewer | Technical Director, Chief Software Architect, Integration Manager, Cross-Engine Portability Architect |
| Animation QA Specialist | Cinematic & Animation Director |
| Mobile Device QA Specialist | HUD & Telemetry Engineer, Input Systems Engineer, Mobile Optimization Engineer |
| Console QA Specialist | Console Compatibility Engineer |
| Economy Balance Reviewer | Economy Designer |
| Story Consistency Reviewer | Mission Framework Engineer, Narrative Director, Character & Dialogue Designer |
| Monetization Auditor | Monetization Engineer |
| Player Experience Reviewer | Executive Producer, Game Director, Gameplay Systems Designer, Racing Mode Designer, Environmental Audio Designer, Accessibility & Localization Engineer |
| Final Release Inspector | Build & DevOps Engineer, GitHub & Repository Manager, Roblox Publishing Engineer |
