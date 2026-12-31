# Game design

The player returns to a regional car scene with a worn starter car and builds a name through craft, not through payment.

## State

* **Implemented and tested offline:** vehicle physics, damage, failure and repair rules, core services, vehicle data.
* **In work:** Roblox runtime, proving ground, hero car model.
* **Planned:** everything else on this page. `TASK_STATUS.md` has the exact state.

## Core loop

Drive, earn, decide, work on the car, drive differently.

| Session | Player has | Measured by |
|---|---|---|
| 10 minutes | driven one job or race and seen a result on the car | Time to first drive under 2 minutes |
| 30 minutes | earned, repaired and chosen one change | Changes per session |
| 90 minutes | reached a rival, a street or a car that was out of reach | Progress without repeating the same event three times |

## Pillars

1. **The car talks.** Grip, heat, wear and damage are heard and felt before a warning appears.
2. **Changes have a price beyond money.** Every part gives something up; no part is best everywhere.
3. **The city notices.** Traffic, police and locals react to what they saw, not to hidden state.
4. **Losing continues the story.** A wreck, a lost race or a fine leads to another drive. There is no unwinnable state.

## Systems and the decision each one creates

| System | Decision |
|---|---|
| Tire and brake temperature | Push now or save the car for the last sector |
| Damage by component | Finish with a bent arm, or stop |
| Workshop | Fast, cheap or original repair |
| Tuning | One car for everything, or the right car for one road |
| Police pursuit | Outrun, hide or stop and pay |
| Used cars | Price against hidden history, revealed by inspection |
| Weather | Change tires, change route or wait |
| Reputation | Whom to help, whom to beat |

## Modes

Sprint, circuit, touge duel, drift, time attack, delivery and free roam. Each rewards a different skill. Opponents drive the
same physics; difficulty changes their skill, never hidden power. No rubber banding.

## Driving help

Assists are offered per device and can be switched off separately. They never change engine power or grip, and the
choice is shown on public leaderboards.

## Rules for progression

* Every car can be earned by playing. Target hours per car are published in the economy data.
* Rewards come from the server and are granted once.
* A tow and a basic repair are always affordable, so nobody is stranded.
* No daily obligation, no countdown pressure, no paid advantage (`MONETIZATION_POLICY.md`).

## Content frame

Fictional places, makers and people. No alcohol, no gambling, no injuries shown; pedestrians always evade. Illegal
street racing is told with consequences. The content questionnaire is answered from the real build before release.

## Rejected

| Idea | Reason |
|---|---|
| Single health bar | Hides the cause and removes diagnosis |
| Paid random parts | Unfair and restricted by policy |
| Fuel stops with waiting time | No decision, only delay |
| Police that always know the position | Makes hiding pointless |
