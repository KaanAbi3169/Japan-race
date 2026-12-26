# Vehicle physics specification

Implementation: `src/physics`. Contract types: `src/physics/Types.luau`. All SI.
Verified by `tests/physics_*.spec.luau`; sheet from `luau -O2 --codegen benchmarks/handling.luau`.

## Why a raycast + force model

| Option | Verdict |
|---|---|
| Constraint car (cylinders + springs) | Friction is the engine's box friction: no slip curve, no combined slip, tuning is indirect. Rejected. |
| Raycast suspension, own tire forces | Full control of tire model, cheap, deterministic. **Chosen.** |
| Shapecast suspension | Better on kerbs and edges, several times the query cost. Kept as an upgrade behind `GroundQuery`. |

## Time stepping

The host applies one force per step (60 Hz in Roblox). `Vehicle.step` integrates a private rigid body at 240 Hz and
tires/drivetrain at 960 Hz and returns the mean wrench. 0-100 and 100-0 at 60 and 240 Hz host rate differ by < 0.1 %.
Ground is one contact plane per wheel and host step, so edges shorter than the distance travelled in 1/60 s
(0.7 m at 150 km/h) are sampled, not integrated. Road meshes must therefore be smooth.

## Tire

* Slip `s = V_slip / max(|V|, |wR|)` - brush-model slip, bounded, no singularity at standstill.
* Carcass: `L ds/dt = V_slip - V_ref s`, implicit. At standstill this is a spring, so parked cars hold on slopes.
* Force: normalised Magic Formula (`E = 0`), `C = 2 - (2/pi) asin(slide/peak)`, `B = tan(pi / 2C)`; peak exactly at 1.
* Combined slip: similarity method below the peak, blending to the true sliding direction above it.
* Grip factors: load, temperature (surface 70 % / core 30 %), wear, pressure, standing water with a hydroplaning onset
  from `9 sqrt(p[psi])` knots.
* Not modelled: aligning torque, turn slip, wheel-hop (unsprung mass is part of the body), tread temperature profile.

## Suspension

Spring, progressive bump stop, digressive bump/rebound damping, anti-roll bar, geometric transfer through the roll centre,
camber gain, toe, Ackermann. Hardpoints are derived so that the car rests exactly at `cgHeight`.
Anti-dive / anti-squat geometry is not modelled.

## Engine and drivetrain

Net full-load curve x boost, throttle lag, friction, idle governor, limiter hysteresis, coolant model, fuel by BSFC
plus part-load losses, injection cut on the overrun. The pedal is drive-by-wire: from 5 % travel on, crank torque is
pedal x full load, so there is no dead zone. The automatic holds a gear when the road resists by more than 1 m/s^2 and
the next gear could not hold the speed (no hunting on hills).
Clutch, limited-slip differentials, centre lock and brakes are all solved as "torque that locks within this substep,
clamped to capacity": one stable formulation for stick and slip.
Automatic mode uses the same clutch (no torque-converter multiplication).

## Assists

ABS and traction control limit torque to `grip * load * mu * R * (1 + 1.6 (1 - slip/peak))` using wheel speed.
Feeding back the lagging carcass slip was tried first and limit-cycled (53 m instead of 39 m from 100 km/h).
ESC compares yaw rate with a reference bicycle model (lagged by 1/8 s, so a slalom does not trigger it) and brakes single wheels. All need `condition.electronics > 0.3`.
Driving profiles may only change assists and input curves, never the vehicle parameters.

## Calibration status

Numbers are plausibility-calibrated against general class expectations, not against measured data of any real car.
Status: simulated only. NOT RUN IN STUDIO.
