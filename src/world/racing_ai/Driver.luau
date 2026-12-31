--!strict
--!native
--[[
	An opponent at the wheel. Reads the pose of his own car and the cars around him and writes the same
	`Types.Controls` record a player fills. He knows the road, his car's data sheet and what can be seen from the seat;
	he gets no grip, power or time from anybody, and he does not know his place or how far away the player is.

	Host: `new` when the grid is formed, `update` before every vehicle step, `setWater` when the weather changes,
	`inspect` after damage. `driver.wantsReset` asks for a new place on the road: `resetPlace`, move the car, `reset`.
	`finished` and `retired` cars slow down at the side and may be taken away. Deterministic for equal inputs and seed.
]]
local Pace = require("./Pace")
local PhysicsTypes = require("../../physics/Types")
local RacingLine = require("./RacingLine")
local Racecraft = require("./Racecraft")
local Ribbon = require("./Ribbon")
local Rng = require("../../core/Rng")
local Sight = require("./Sight")
local Skill = require("./Skill")
local Units = require("../../shared/Units")

export type State = "grid" | "race" | "recover" | "done" | "retired"
export type Car = Sight.Car
export type Options = {
	ribbon: Ribbon.Ribbon,
	line: RacingLine.Line,
	spec: PhysicsTypes.VehicleSpec,
	figures: Pace.Figures,
	skill: number, -- 0..1
	seed: number,
	greenAt: number, -- s, clock of `update`
	laps: number?,
	grip: number?, -- of the road beyond the water on it, 1 = asphalt; see setGrip
	water: number?, -- mm, see setWater
}
type Mistake = { kind: "late" | "wide" | "timid", untilS: number, size: number }
-- What the car can still do, shares of the whole car
type Damage = { grip: number, brake: number, steering: number, assists: boolean }
export type Driver = {
	state: State,
	wantsReset: boolean,
	finished: boolean, -- over the line; the host may remove him a few seconds later
	skill: Skill.Skill,
	distance: number, -- m driven past the start line, negative on the grid
	mistakes: number, -- made so far
	ribbon: Ribbon.Ribbon,
	path: RacingLine.Line,
	_figures: Pace.Figures,
	_spec: PhysicsTypes.VehicleSpec,
	_rng: Rng.Rng,
	_middle: RacingLine.Line,
	_profile: { number },
	_aside: { number }, -- the same beside the own line
	_grip: number,
	_water: number, -- mm
	_wet: { number }?, -- share of the grip by speed, from Pace.wet
	_damage: Damage,
	_wideAt: number, -- when he last ran wide
	_form: number, -- factor on grip and braking in this race
	_feel: number, -- factor on the speed until the next corner
	_bite: number, -- m/s2 the brakes give at full pedal, cold and with enough grip
	_goAt: number,
	_finish: number,
	_station: number?,
	_shift: number, -- m right of the own line he steers for
	_steady: number, -- 1 while he keeps a place across the road, 0 on the own line
	_crossing: number, -- m/s to the right, his own change of place
	_shiftSpeed: number,
	_trim: number, -- 1/m, steering correction learnt in the corner
	_wander: number,
	_wanderTo: number,
	_wanderAt: number, -- distance of the next change
	_sight: Sight.Sight,
	_seen: { Racecraft.Seen }, -- what he acts on
	_cars: { Car },
	_me: Car?,
	_look: number, -- time of the next look at the others
	_decision: Racecraft.Decision?,
	_holdSide: number,
	_lane: number?, -- d he keeps while somebody is beside him
	_sideSince: number,
	_passSince: number, -- when the pass under way last gained ground
	_patientUntil: number,
	_backing: boolean, -- makes room to steer round a standing car
	_backingSince: number,
	_resets: { number }, -- when he was put back on the road
	_now: number,
	_lineSpeed: number, -- m/s at the start of slowing down for good
	_stopFrom: number, -- distance there
	_stopAt: number, -- distance at which he will stand
	_mistake: Mistake?,
	_inCorner: boolean,
	_stillFor: number,
	_bestDistance: number,
	_noProgress: number,
	_onRoad: number, -- last station where he was on the road
	_lostFor: number, -- s far away from the road
	_reversing: boolean,
	_phaseTime: number,
	_waited: number,
	_phaseFrom: number,
	_steer: number,
	_throttle: number,
	_brake: number,
}

local Driver = {}

local MOST_GRIP = 0.9 -- share nobody plans to exceed, on his best day
local LOOK_INTERVAL = 0.1 -- s
local COMMIT = 2.5 -- s he sticks to the side of a pass
local GIVE_UP, WAIT = 4, 5 -- s without gaining on the car ahead; then behind it before the next try
local FAR_OFF = 1.3 -- m; further off he crosses no faster than from here
local CROSS_ACCELERATION = 3 -- m/s2 at most when he changes his place across the road
local SQUEEZE = 0.1 -- m
local HOLD = 1.2 -- m from the middle, his side on a straight with somebody close behind
local PEDAL_RATE = 6 -- 1/s, as the keys of a player in src/roblox/InputLogic.luau
local STEER_RATE = 5 -- 1/s, as his keys return the wheel; a stick has no limit
local SETTLE = 0.26 -- s, time constant of steering back to the line
local ANSWER = 0.3 -- s from the steering wheel to the tires
local SLIDE = 0.09 -- rad between nose and motion that call for opposite lock
local RESET_AFTER = 9 -- s without getting anywhere
local TURN_AFTER = 14 -- s, the same while he turns round
local JAM_AFTER = 20 -- s, the same behind others who stand as well
local RESETS, RESETS_WITHIN = 3, 90 -- so many resets in so many seconds and he gives up
local RUN_OUT = 200 -- m after the finish to stop, more if he is fast and has the road
local COAST = 3.5 -- m/s2, slowing down after the finish
local GETAWAY = 1.5 -- s after his start in which a standing car ahead may still be about to go
local PULL_OUT, TURN_ROUND = 5, 9 -- s he needs to get going, and to turn round first
local BEFORE_GATE = 12 -- m
local GIVE_WAY = 4 -- s
local WAIT_FOR = 15 -- s at most for others to pass
local MANOEUVRE = 6 -- m/s; slower he steers round a standing car by hand, not along a line
local ASIDE_BELOW = 20 -- m/s, then he makes room on the left

local function wrapAngle(a: number): number
	return (a + math.pi) % (2 * math.pi) - math.pi
end

local function approach(from: number, to: number, step: number): number
	return from + math.clamp(to - from, -step, step)
end

--[[
	Lock the steering assist leaves at a speed, the same formula as `steerLimit` in src/physics/Vehicle.luau: the
	driver has to know how far the wheels follow his hands. Checked against the telemetry in tests/racing_ai.spec.luau.
]]
function Driver.lock(spec: PhysicsTypes.VehicleSpec, speed: number, slip: number): number
	local full = spec.maxSteerAngle
	if speed < 5 then
		return full
	end
	local useful = math.atan(spec.wheelbase * spec.frontTire.peakMuLat * Units.GRAVITY / (speed * speed))
		+ 1.4 * math.asin(math.min(spec.frontTire.peakSlipLat, 0.9))
		+ math.abs(slip)
	local t = math.clamp((speed - 5) / 7, 0, 1)
	return full + (math.min(full, useful) - full) * t * t * (3 - 2 * t)
end

-- Share of the dry grip the road and the tires have at a speed
local function hold(driver: Driver, speed: number): number
	local wet = driver._wet
	return driver._grip * driver._damage.grip * (if wet then wet[math.clamp(speed // 1 + 1, 1, #wet)] else 1)
end

local function plan(driver: Driver)
	local ribbon, skill, figures, damage = driver.ribbon, driver.skill, driver._figures, driver._damage
	local form = driver._form * driver._grip * damage.grip
	local grip, brake = skill.grip * form, skill.brake * form * damage.brake
	if not damage.assists then
		brake *= 0.7 -- no ABS: braking by feel
	end
	local wet = Pace.wet(driver._spec, driver._water, figures.top)
	driver._wet = wet
	Pace.profile(driver.path, figures, ribbon.closed, grip, brake, driver._profile, wet)
	Pace.profile(driver._middle, figures, ribbon.closed, grip * 0.92, brake * 0.92, driver._aside, wet)
end

-- A number around 0 with standard deviation 1 that is never beyond 3
local function sway(rng: Rng.Rng): number
	return (rng:next() + rng:next() + rng:next() - 1.5) * 2
end

-- A host that knows no better passes NaN: that counts as dry asphalt
local function share(grip: number): number
	return if grip == grip then math.clamp(grip, 0.1, 1) else 1
end

function Driver.new(options: Options): Driver
	local ribbon, line = options.ribbon, options.line
	local skill = Skill.of(options.skill)
	local spec = options.spec
	local brakes = spec.brakes
	local count = ribbon.count
	local offset, zero = table.create(count, 0), table.create(count, 0)
	for i = 1, count do
		offset[i] = math.clamp(line.offset[i] * skill.line, line.low[i], line.high[i])
	end
	local rng = Rng.new(options.seed)
	local goAt = options.greenAt + math.max(skill.launch * rng:range(0.8, 1.3), Skill.LEAST_LAUNCH)
	local driver: Driver = {
		state = "grid" :: State,
		finished = false,
		wantsReset = false,
		skill = skill,
		distance = -math.huge,
		mistakes = 0,
		ribbon = ribbon,
		path = RacingLine.describe(ribbon, offset, line.low, line.high),
		_figures = options.figures,
		_spec = options.spec,
		_rng = rng,
		_middle = RacingLine.describe(ribbon, zero, line.low, line.high),
		_profile = table.create(count, 0),
		_aside = table.create(count, 0),
		_grip = share(options.grip or 1),
		_water = if (options.water or 0) > 0 then options.water :: number else 0,
		_wet = nil,
		_damage = { grip = 1, brake = 1, steering = 1, assists = true },
		_form = math.min(1 + sway(rng) * skill.form, MOST_GRIP / skill.grip),
		_wideAt = 0,
		_feel = 1,
		_bite = 2
			* (brakes.maxTorqueFront / spec.frontTire.radius + brakes.maxTorqueRear / spec.rearTire.radius)
			/ spec.mass,
		_goAt = goAt,
		_finish = ribbon.finish - ribbon.start + ((options.laps or 1) - 1) * ribbon.count * ribbon.step,
		_station = nil,
		_shift = 0,
		_steady = 0,
		_crossing = 0,
		_shiftSpeed = 0,
		_trim = 0,
		_wander = 0,
		_wanderTo = 0,
		_wanderAt = 0,
		_sight = Sight.new(),
		_seen = {},
		_cars = {},
		_me = nil,
		_look = 0,
		_decision = nil,
		_holdSide = 0,
		_lane = nil,
		_sideSince = 0,
		_passSince = 0,
		_patientUntil = 0,
		_backing = false,
		_backingSince = 0,
		_resets = {},
		_now = 0,
		_lineSpeed = 0,
		_stopFrom = 0,
		_stopAt = 0,
		_mistake = nil,
		_inCorner = false,
		_stillFor = 0,
		_bestDistance = -math.huge,
		_noProgress = 0,
		_onRoad = 1,
		_lostFor = 0,
		_reversing = false,
		_phaseTime = 0,
		_waited = 0,
		_phaseFrom = 0,
		_steer = 0,
		_throttle = 0,
		_brake = 0,
	}
	plan(driver)
	return driver
end

--[[
	Water on the road in mm, `waterDepth` of the weather. The driver works out what is left of the grip at every speed
	and from which speed the tires float. Costs two speed profiles, so changes below 0.02 mm are ignored.
]]
function Driver.setWater(driver: Driver, depth: number)
	if math.abs(depth - driver._water) < 0.02 and (depth > 0 or driver._water == 0) or depth ~= depth then
		return
	end
	driver._water = math.max(depth, 0)
	plan(driver)
end

-- Any other loss of grip that everybody sees, such as snow: 1 = asphalt. Water belongs to setWater.
function Driver.setGrip(driver: Driver, grip: number)
	driver._grip = share(grip)
	plan(driver)
end

-- After repairs or damage that changed what the car can do.
function Driver.setFigures(driver: Driver, figures: Pace.Figures)
	driver._figures = figures
	plan(driver)
end

-- He is out of the race: pulls over and stops.
function Driver.giveUp(driver: Driver)
	if driver.state ~= "done" then
		driver.state = "retired"
	end
	driver.wantsReset = false
end

--[[
	Looks at the state of his car: drives with what is left, or gives up when it cannot be raced any more. Cheap while
	nothing has changed.
]]
function Driver.inspect(driver: Driver, condition: PhysicsTypes.Condition)
	local brake, grip = 0, 1
	for _, wheel in condition.wheels do
		if not wheel.attached then
			Driver.giveUp(driver)
			return
		end
		brake += wheel.brake / #condition.wheels
		grip = math.min(grip, 0.65 + 0.35 * wheel.inflation)
	end
	if brake < 0.25 or condition.steering < 0.35 or condition.engine < 0.1 then
		Driver.giveUp(driver)
		return
	end
	local damage = driver._damage
	local assists = condition.electronics >= 0.3
	if
		math.abs(damage.brake - brake) + math.abs(damage.grip - grip) > 0.03
		or math.abs(damage.steering - condition.steering) > 0.03
		or damage.assists ~= assists
	then
		driver._damage = { grip = grip, brake = brake, steering = condition.steering, assists = assists }
		plan(driver)
	end
end

-- What his lamps show: brakes, hazard warning, indicator (-1 left, 0 none, 1 right).
function Driver.lights(driver: Driver): (boolean, boolean, number)
	local decision = driver._decision
	local hazard = driver.state == "retired" or driver.state == "recover"
	return driver._brake > 0.05, hazard, if hazard or not decision then 0 else decision.side
end

-- After the host has moved the car: forget speeds and look again where the road is.
function Driver.reset(driver: Driver)
	if driver.wantsReset then
		local resets = driver._resets
		table.insert(resets, driver._now)
		if #resets >= RESETS and resets[#resets - RESETS + 1] > driver._now - RESETS_WITHIN then
			Driver.giveUp(driver)
		end
	end
	driver._station = nil
	driver.wantsReset, driver._backing = false, false
	driver._stillFor, driver._noProgress, driver._lostFor = 0, 0, 0
	driver._bestDistance = -math.huge
	driver._steer, driver._throttle, driver._brake = 0, 0, 0
	driver._mistake, driver._decision = nil, nil
	if driver.state == "recover" then
		driver.state = "race"
	end
end

-- He drove past a gate (`missed` in src/race): asks to be put back on the road just before it. Does nothing while the
-- gate is ahead of him, so the host may call it as long as `missed` is set.
function Driver.goBack(driver: Driver, gate: vector)
	local ribbon, station = driver.ribbon, driver._station
	if not station or driver.wantsReset or driver.state ~= "race" and driver.state ~= "recover" then
		return
	end
	local i = Ribbon.locate(ribbon, gate.x, gate.z)
	local ahead = i - station
	if ribbon.closed then
		ahead = (ahead + ribbon.count / 2) % ribbon.count - ribbon.count / 2
	end
	if ahead < 0 then
		driver._onRoad = Ribbon.at(ribbon, i - math.ceil(BEFORE_GATE / ribbon.step))
		driver.wantsReset = true
	end
end

--[[
	Where the car should stand after a reset: on the road where it is stuck or a little further back, so that he misses
	no gate, facing along it. Heading 0 = -Z, + = left. Never on or right in front of another car; nil = no room now,
	ask again at the next step. `cars` as for `update`, the last ones by default.
]]
function Driver.resetPlace(driver: Driver, cars: { Car }?): (vector?, number?)
	local ribbon, path = driver.ribbon, driver.path
	local me = driver._me
	local others: { { s: number, d: number, v: number, along: number, across: number } } = {}
	for _, car in cars or driver._cars do
		if me and Sight.isSelf(car, me) or not Sight.finite(car.position) then
			continue
		end
		local i, f, d = Ribbon.locate(ribbon, car.position.x, car.position.z)
		local along = math.min(math.abs(car.back.x * ribbon.tx[i] + car.back.z * ribbon.tz[i]), 1)
		local across = math.sqrt(1 - along * along)
		table.insert(others, {
			s = (i - 1 + f) * ribbon.step,
			d = d,
			v = car.velocity.x * ribbon.tx[i] + car.velocity.z * ribbon.tz[i],
			along = car.halfLength * along + car.halfWidth * across,
			across = car.halfWidth * along + car.halfLength * across,
		})
	end
	local halfLength, halfWidth = driver._spec.length / 2, driver._spec.width / 2
	local lap = ribbon.count * ribbon.step
	for back = 0, 60, 2 do
		local i = driver._onRoad - back
		if i < 1 and not ribbon.closed then
			break
		end
		i = Ribbon.at(ribbon, i)
		for _, d in { path.offset[i], path.low[i] + 0.1, path.high[i] - 0.1 } do
			local free = true
			for _, other in others do
				local ahead = other.s - (i - 1) * ribbon.step
				if ribbon.closed then
					ahead = (ahead + lap / 2) % lap - lap / 2
				end
				local coming = if ahead < 0 then math.max(other.v, 0) else math.max(-other.v, 0)
				if
					math.abs(ahead) < halfLength + other.along + 4 + coming * PULL_OUT
					and math.abs(d - other.d) < halfWidth + other.across + 0.5
				then
					free = false
					break
				end
			end
			if free then
				return Ribbon.point(ribbon, i, d), math.atan2(-ribbon.tx[i], -ribbon.tz[i])
			end
		end
	end
	return nil, nil
end

-- The road between the kerbs that stays free over the next stations
local function corridor(ribbon: Ribbon.Ribbon, path: RacingLine.Line, i: number, stations: number): (number, number)
	local low, high = -math.huge, math.huge
	for k = 0, stations, 2 do
		local m = Ribbon.at(ribbon, i + k)
		low = math.max(low, path.low[m])
		high = math.min(high, path.high[m])
	end
	return low, high
end

-- At the start of the braking zone of a corner: does he misjudge it?
local function judge(driver: Driver, slows: boolean)
	if slows and not driver._inCorner then
		local rng, skill = driver._rng, driver.skill
		driver._feel = math.min(1 + sway(rng) * skill.feel, math.sqrt(MOST_GRIP / skill.grip))
		if rng:next() < skill.mistakes then
			local kinds: { "late" | "wide" | "timid" } = { "late", "wide", "timid" }
			local kind = rng:pick(kinds)
			driver.mistakes += 1
			driver._mistake = {
				kind = kind,
				untilS = driver.distance + rng:range(35, 80),
				size = rng:range(0.4, 1),
			}
		end
	end
	driver._inCorner = slows
	local mistake = driver._mistake
	if mistake and driver.distance > mistake.untilS then
		driver._mistake = nil
	end
end

local function release(controls: PhysicsTypes.Controls)
	controls.handbrake = 0
	controls.clutch = 0
	controls.shiftUp = false
	controls.shiftDown = false
	controls.reverseRequested = false
end

function Driver.update(
	driver: Driver,
	now: number,
	dt: number,
	body: PhysicsTypes.BodyState,
	cars: { Car },
	me: Car,
	controls: PhysicsTypes.Controls
)
	local ribbon, path, skill, spec, figures = driver.ribbon, driver.path, driver.skill, driver._spec, driver._figures
	local step, count = ribbon.step, ribbon.count
	local at = Ribbon.at
	release(controls)
	local finite = Sight.finite
	if
		not (dt > 0 and dt < math.huge)
		or not (finite(body.position) and finite(body.velocity) and finite(body.back) and finite(body.angularVelocity))
	then
		-- Nothing to go by: hands and feet stay where they are
		controls.steer = driver._steer
		controls.brake = if driver.state == "grid" then 1 else driver._brake
		controls.throttle = if controls.brake > 0.05 then 0 else driver._throttle
		return
	end
	driver._now, driver._cars, driver._me = now, cars, me

	-- Where am I?
	local position = body.position
	local first = driver._station == nil
	local i, f, d = Ribbon.locate(ribbon, position.x, position.z, driver._station)
	local s: number = (i - 1 + f) * step
	if first then
		local distance = s - ribbon.start
		if ribbon.closed and driver.distance == -math.huge and distance > count * step / 2 then
			distance -= count * step
		elseif driver.distance > -math.huge and ribbon.closed then
			local lap = count * step
			distance = driver.distance + (distance - driver.distance + lap / 2) % lap - lap / 2
		end
		driver.distance = distance
	else
		local moved = s - (driver.distance + ribbon.start)
		if ribbon.closed then
			local lap = count * step
			moved = (moved + lap / 2) % lap - lap / 2
		end
		driver.distance += moved
	end
	driver._station = i
	local j = at(ribbon, i + 1)
	local function mix(values: { number }): number
		return values[i] + (values[j] - values[i]) * f
	end
	local own = mix(path.offset)
	if first then
		driver._shift, driver._shiftSpeed, driver._crossing = d - own, 0, 0
		if ribbon.ownLanes and driver.state == "grid" then
			driver._wander = d
			driver._wanderTo = d
		end
	end

	local tx, tz = mix(ribbon.tx), mix(ribbon.tz)
	local size = math.sqrt(tx * tx + tz * tz)
	tx /= size
	tz /= size
	local velocity = body.velocity
	local forward = -body.back
	local speed = vector.dot(velocity, forward)
	local slip = if speed > 3 then math.atan2(vector.dot(velocity, body.right), speed) else 0
	-- Angle of the nose to the road, + = left
	local yaw = math.atan2(tz * forward.x - tx * forward.z, tx * forward.x + tz * forward.z)

	if driver.state == "grid" then
		controls.throttle, controls.brake, controls.steer = 0, 1, 0
		if now >= driver._look then
			driver._look = now + LOOK_INTERVAL
			Sight.look(driver._sight, ribbon, path.offset, now, cars, me, i, driver.distance)
		end
		if now < driver._goAt then
			return
		end
		driver.state = "race"
	end
	if not driver.finished and driver.distance >= driver._finish and driver.state ~= "retired" then
		driver.state, driver.finished = "done", true
		driver.wantsReset = false
	end
	local over = driver.state == "done" or driver.state == "retired"
	if over and driver._stopAt == 0 then
		driver._lineSpeed = math.max(speed, 5)
		local length = math.max(RUN_OUT, speed * speed / (2 * COAST))
		if driver.state == "retired" then
			length = speed * speed / (2 * COAST)
		end
		if not ribbon.closed then
			length = math.clamp(length, 1, math.max((count - 1) * step - s - 6, 1))
		end
		driver._stopFrom, driver._stopAt = driver.distance, driver.distance + length
	end

	-- Slow drift around the line: nobody is a machine
	if driver.distance >= driver._wanderAt and not ribbon.ownLanes then
		driver._wanderAt = driver.distance + driver._rng:range(40, 120)
		driver._wanderTo = driver._rng:range(-1, 1) * skill.wander
	end
	driver._wander = approach(driver._wander, driver._wanderTo, 0.3 * dt)

	-- Speed the road allows here and a moment ahead
	local reach = math.max(speed, 0) * 0.12
	local ahead = f + reach / step
	local ia = at(ribbon, i + ahead // 1)
	local ib = at(ribbon, ia + 1)
	local fa = ahead % 1
	local weight = math.clamp(math.abs(driver._shift - driver._wander) / 1.5, 0, 1)
	if ribbon.ownLanes then
		weight = 0
	end
	local profile, aside = driver._profile, driver._aside
	local va = profile[ia] + (aside[ia] - profile[ia]) * weight
	local vb = profile[ib] + (aside[ib] - profile[ib]) * weight
	local target = (va + (vb - va) * fa) * driver._feel
	local slope = (vb * vb - va * va) / (2 * step)

	judge(driver, slope < -1.5 and speed > target * 0.9)
	local mistake = driver._mistake
	local extra = 0
	if mistake then
		if mistake.kind == "late" then
			-- Carries more speed into the corner than planned, at most what the tires can just take
			local spare = math.sqrt(math.min(1.12, 1 / skill.grip))
			target *= 1 + (spare - 1) * mistake.size
		elseif mistake.kind == "timid" then
			target *= 1 - 0.14 * mistake.size
		else
			extra = math.sign(path.curvature[ia]) * 0.7 * mistake.size -- outwards
		end
	end

	-- The others
	if now >= driver._look then
		driver._look = now + LOOK_INTERVAL
		if #cars > 1 then
			Sight.look(driver._sight, ribbon, path.offset, now, cars, me, i, driver.distance)
			local seen = Sight.recall(driver._sight, now, skill.reaction)
			driver._seen = seen
			if #seen > 0 then
				local low, high = corridor(ribbon, path, i, math.max(3, math.ceil((6 + speed * 0.9) / step)))
				local m = at(ribbon, i + math.ceil(speed * 0.8 / step))
				-- Next to another car the kerb may be closer than usual. Outside the lanes of his direction, as on
				-- the grid, the road he is on counts until he is back.
				low = if d < low - 1.5 then d else low - SQUEEZE
				high = if d > high + 1.5 then d else high + SQUEEZE
				local parking = over and not ribbon.ownLanes
				-- What the road allows beside the own line over the next second
				local beside = math.huge
				for k = 0, math.ceil(speed / step), 2 do
					beside = math.min(beside, aside[at(ribbon, i + k)])
				end
				local previous = driver._decision
				local side = if previous then previous.side else 0
				local decision = Racecraft.decide({
					s = driver.distance,
					d = d,
					v = speed,
					nose = -math.sin(yaw),
					halfWidth = me.halfWidth,
					halfLength = me.halfLength,
					pace = math.max(math.min(target, beside), 1),
					sway = driver._wander,
					bay = if parking then path.low[m] + 0.4 else nil,
					low = low,
					high = high,
					brake = figures.brake
						* hold(driver, speed)
						* driver._damage.brake
						* math.max(skill.brake, 0.5)
						* 0.8,
					reaction = skill.reaction * 0.5 + LOOK_INTERVAL,
					room = skill.room,
					side = side,
					committed = side ~= 0 and now < driver._sideSince + COMMIT,
					patient = now < driver._patientUntil,
					starting = now < driver._goAt + GETAWAY,
					backing = driver._backing,
				}, seen)
				driver._decision = decision
				if decision.side ~= side then
					driver._sideSince = now
				end
				if decision.side == 0 or decision.gaining then
					driver._passSince = now
				elseif now > driver._passSince + GIVE_UP then
					driver._patientUntil = now + WAIT
				end
			else
				driver._decision = nil
			end
		else
			driver._decision, driver._seen = nil, {}
		end
	end
	local decision = driver._decision

	-- Place across the road
	local wanted = driver._wander + extra
	local cap = math.huge
	local coasting, coast = false, COAST
	local fixed = false
	if over and speed < ASIDE_BELOW and not ribbon.ownLanes then
		-- Not in front of somebody who still races, he keeps his place until that one is past
		local clear = Sight.around(driver._seen, driver.distance, d, me.halfWidth, me.halfLength) > GIVE_WAY
		wanted = (if clear then path.low[ia] + 0.4 else math.clamp(d, path.low[ia], path.high[ia])) - own
		fixed = true
	end
	if not decision or not decision.pressed or target < speed + 3 then
		driver._holdSide = 0
	end
	if decision then
		local here = own
		if decision.want and driver.state == "race" then
			fixed = true
			wanted = decision.want - here
		elseif decision.pressed and driver.state == "race" and target > speed + 6 then
			-- One side is his, the other one is free: no weaving in front of a faster car
			if driver._holdSide == 0 then
				driver._holdSide = if d < 0 then -1 else 1
			end
			wanted = driver._holdSide * HOLD - here
			fixed = true
		elseif decision.beside and not over then
			-- Through the bend side by side: everybody keeps his lane instead of swinging from kerb to kerb
			driver._lane = math.clamp(driver._lane or d, decision.low, decision.high)
			wanted = driver._lane :: number - here
			fixed = true
		end
		if not decision.beside then
			driver._lane = nil
		end
		wanted = math.clamp(here + wanted, decision.low, decision.high) - here
		cap = decision.cap
	end
	wanted = math.clamp(wanted, path.low[ia] - SQUEEZE - path.offset[ia], path.high[ia] + SQUEEZE - path.offset[ia])
	-- A place across the road stands still while the own line runs on: he makes up for the line's own motion
	driver._steady = approach(driver._steady, if fixed then 1 else 0, 1.5 * dt)
	local offsets = path.offset
	local slopeHere = (offsets[j] - offsets[at(ribbon, i - 1)]) / (2 * step)
	local slopeNext = (offsets[at(ribbon, i + 2)] - offsets[i]) / (2 * step)
	local ownSlope = slopeHere + (slopeNext - slopeHere) * f
	local before = driver._crossing
	-- In a bend he only has what the bend leaves him
	local spare = 0.8 * figures.grip * hold(driver, speed) - math.abs(ribbon.curvature[ia]) * speed * speed
	local hurry = math.clamp(spare, 0.8, CROSS_ACCELERATION)
	local quick = math.min(2, 0.4 + 0.12 * math.max(speed, 0))
	-- No faster than he can stop at the place he wants
	local far = wanted - driver._shift
	quick = math.min(quick, math.abs(far) * 1.4, math.sqrt(1.4 * hurry * math.abs(far)))
	driver._crossing = approach(before, math.sign(far) * quick, hurry * dt)
	local crossAcceleration = (driver._crossing - before) / dt
	driver._shiftSpeed = driver._crossing - driver._steady * ownSlope * math.max(speed, 0)
	driver._shift += driver._shiftSpeed * dt

	-- Off the road: slowly back
	local outside = if d < 0 then -d - ribbon.left[i] else d - ribbon.right[i]
	if outside > 0.3 then
		cap = math.min(cap, math.max(8, 24 - 8 * outside))
	end

	-- Ran wide in a bend: the tires hold less than he thought, from now on he takes it easier
	local bend = math.max(math.abs(ribbon.curvature[i]), math.abs(ribbon.curvature[at(ribbon, i - 8)]))
	if
		outside > -0.6
		and (d > 0) == (ribbon.curvature[at(ribbon, i - 8)] > 0)
		and bend > 0.01
		and driver.state == "race"
		and not (decision and decision.beside)
		and now > driver._wideAt + 10
		and driver._form > 0.75
	then
		driver._wideAt = now
		driver._form *= 0.97
		plan(driver)
	end
	if outside <= 0 and not driver.wantsReset then
		driver._onRoad = i
	end
	driver._lostFor = if outside > 4 then driver._lostFor + dt else 0

	-- After the finish, or with a broken car: to the left side and stop
	if over then
		local left = math.max(driver._stopAt - driver.distance, 0)
		coast = driver._lineSpeed ^ 2 / (2 * math.max(driver._stopAt - driver._stopFrom, 1))
		local roll = math.min(math.sqrt(2 * coast * left), driver._lineSpeed)
		coasting = roll < cap
		cap = math.min(cap, roll)
	end

	-- Stuck?
	if driver.distance > driver._bestDistance + 3 then
		driver._bestDistance = driver.distance
		driver._noProgress = 0
	elseif not over then
		driver._noProgress += dt
	end
	local jammed = (cap < 2 or driver._backing) and driver.state == "race"
	local patience = if jammed then JAM_AFTER elseif driver.state == "recover" then TURN_AFTER else RESET_AFTER
	if not over and (driver._noProgress > patience or driver._lostFor > 4) then
		driver.wantsReset = true
	end
	local pace = vector.magnitude(velocity)
	driver._stillFor = if pace < 1 and not jammed then driver._stillFor + dt else 0

	if driver.state == "race" and (driver._stillFor > 1.5 or (math.abs(yaw) > 1.4 and pace < 4)) then
		driver.state = "recover"
		driver._waited = 0
		driver._reversing = true
		driver._phaseTime, driver._phaseFrom = 0, driver.distance
		driver._stillFor = 0
	end

	-- Room behind, and the time until somebody is there
	local arrival, behind, inFront = math.huge, math.huge, math.huge
	if pace < MANOEUVRE then
		arrival, behind, inFront = Sight.around(driver._seen, driver.distance, d, me.halfWidth, me.halfLength)
	end
	local around = decision ~= nil and decision.around and decision.side ~= 0 and driver.state == "race"
	if around and decision and decision.back and behind > 1 and arrival > 2 then
		if not driver._backing then
			driver._backing, driver._backingSince = true, now
		elseif now > driver._backingSince + 6 then
			driver._backing = false
		end
	else
		driver._backing = false
	end

	local steer: number, throttle: number, brake: number
	if around and decision and decision.want and (speed < MANOEUVRE or driver._backing) then
		local across = decision.want - d
		if driver._backing then
			steer = -(yaw + math.sign(across) * 0.15) * 2
			throttle = math.clamp((2 + math.min(speed, 0)) * 0.35, 0, 0.5)
			brake = 0
			if speed > 0.8 then
				throttle, brake = 0, 1
			end
			controls.reverseRequested = speed < 1
		else
			steer = (yaw + math.clamp(across / 3.5, -0.6, 0.6)) * 2.5
			throttle = math.clamp((cap - speed) * 0.25, 0, 0.6)
			brake = 0
			if cap < 0.5 or speed < -0.5 or speed > cap + 1 then
				throttle = 0
				brake = math.clamp((speed - cap) * 0.2 + 0.2, 0.2, 1)
			end
		end
		driver._shift, driver._crossing = d - own, 0
	elseif driver.state == "recover" then
		-- Back away until the nose points along the road, then drive on
		-- Somebody coming? Along the road he is little in the way: let him pass before turning or pulling out
		local need = if math.abs(yaw) > 1 then TURN_ROUND else PULL_OUT
		local waits = arrival < need and pace < 1.5 and math.abs(math.sin(yaw)) < 0.5 and driver._waited < WAIT_FOR
		if waits then
			driver._waited += dt
			driver._stillFor, driver._noProgress = 0, 0
		else
			driver._phaseTime += dt
		end
		local moved = math.abs(driver.distance - driver._phaseFrom)
		local turnBack = if math.abs(yaw) > 0.15 then math.sign(yaw) else math.sign(d)
		if waits then
			steer, throttle, brake = 0, 0, 1
		elseif driver._reversing then
			local room = math.min(ribbon.left[i], ribbon.right[i]) - math.abs(d)
			local outwards = room < 1.2
				and math.abs(yaw) > 0.5
				and vector.dot(velocity, body.back) > 0.3
				and (d > 0) == (yaw > 0)
			local against = driver._stillFor > 1.2 or behind < 1 or arrival < 1.5
			if (math.abs(yaw) < 0.3 and moved > 2.5) or moved > 7 or driver._phaseTime > 4 or outwards or against then
				driver._reversing = false
				driver._stillFor = 0
				driver._phaseTime, driver._phaseFrom = 0, driver.distance
			end
			steer = -turnBack
			throttle = math.clamp((3 + math.min(speed, 0)) * 0.35, 0, 0.6)
			brake = if speed > 0.8 then 1 else 0
			if brake > 0 then
				throttle = 0
			end
			controls.reverseRequested = speed < 1
		else
			if speed < -0.5 then
				throttle, brake = 0, 1
				driver._stillFor = 0
			else
				throttle = math.clamp((5 - speed) * 0.25, 0.1, 0.7)
				brake = 0
			end
			steer = math.clamp(math.sin(yaw) * 2 - math.clamp(d, -2, 2) * 0.12, -1, 1)
			if math.abs(yaw) > 1.6 then
				steer = turnBack
			end
			if math.abs(yaw) < 0.45 and speed > 3.5 then
				driver.state = "race"
				driver._bestDistance, driver._noProgress = driver.distance, 0
				driver._shift, driver._shiftSpeed, driver._crossing = d - own, 0, 0
				driver._decision = nil
			elseif driver._stillFor > 1.5 or driver._phaseTime > 6 or inFront < 1 and math.abs(yaw) > 0.2 then
				driver._reversing = true
				driver._phaseTime, driver._phaseFrom = 0, driver.distance
				driver._stillFor = 0
			end
		end
	else
		-- Steering: curvature of the line ahead, corrected by place and direction of motion
		local curvatureHere = mix(ribbon.curvature)
		local k = path.curvature[ia] + (path.curvature[ib] - path.curvature[ia]) * fa
		local parallel = ribbon.curvature[ia] / math.max(1 + d * ribbon.curvature[ia], 0.3)
		k += (parallel - k) * driver._steady
		local vf = velocity.x * tx + velocity.z * tz
		local vr = -velocity.x * tz + velocity.z * tx
		local direction = if vf > 3 then math.atan2(vr, vf) else -yaw
		local stretch = math.max(1 + d * curvatureHere, 0.3)
		local lineSlope = ownSlope / stretch
		lineSlope += driver._shiftSpeed / math.max(vf, 3)
		if driver._shift ~= 0 then
			lineSlope = math.clamp(lineSlope, -0.3, 0.3)
		end
		-- Where the car will be once the tires have answered the hands
		-- (about the vertical, not about his roof: they differ on a banked track)
		local swing = -body.angularVelocity.y + k * math.max(speed, 0)
		local slant = wrapAngle(direction - math.atan(lineSlope)) + swing * ANSWER
		local offLine = d - own - driver._shift + slant * math.max(speed, 0) * ANSWER
		local length = math.max(4.5, speed * SETTLE)
		-- Far off he comes back at an angle, not straight across
		local bound = math.min(0.6 * length, FAR_OFF * math.max(30 / math.max(math.abs(speed), 1), 1))
		offLine = math.clamp(offLine, -bound, bound)
		local correct = -offLine / (length * length) - 2.2 / length * slant
		local most = 0.5 * figures.grip / math.max(speed * speed, 9)
		-- What is left over in a long corner he learns while driving, but not from a change of place
		local learn = if math.abs(correct) < most
				and math.abs(offLine) < 1.5
				and math.abs(driver._crossing) < 0.4
			then 0.8
			else 0
		local trim = driver._trim - offLine / (length * length) * learn * dt
		driver._trim = math.clamp(trim * (1 - 0.3 * dt), -0.4 * most, 0.4 * most)
		local command = -k
			+ crossAcceleration / math.max(vf * vf, 64)
			+ driver._trim
			+ math.clamp(correct, -math.max(most, 0.02), math.max(most, 0.02))
		-- The tires need slip only for the part the crossfall does not carry
		local sideways = command * speed * speed + Units.GRAVITY * mix(ribbon.bank)
		local angle = math.atan(command * spec.wheelbase) + figures.understeer * sideways
		if math.abs(slip) > SLIDE then
			angle += slip - math.sign(slip) * SLIDE
		end
		steer = angle / (Driver.lock(spec, math.abs(speed), slip) * driver._damage.steering)

		-- Pedals
		local wish = math.min(target, cap)
		local free = target <= cap
		-- m/s2 along the road
		local need = if not free and coasting then -coast elseif free and speed > target - 1.5 then slope else 0
		local climb = Units.GRAVITY * mix(path.grade)
		local v = math.max(speed, 0)
		local pull = math.max(figures.accel[math.min(v // 1 + 1, #figures.accel)], 0.4)
		local drag = 0.3 + 0.0004 * v * v + 0.06 * math.abs(k) * v * v
		throttle = (wish - speed) * 0.5 + (math.max(need, 0) + climb + drag) / (pull + 0.5)
		brake = 0
		if need < -0.8 or speed > wish + 0.4 then
			brake = (-need - climb - drag - 0.5) / driver._bite + (speed - wish) * (if free then 0.22 else 0.35)
			if brake > 0 then
				throttle = 0
			end
			brake = math.min(brake, 1.1 * figures.brake * hold(driver, v) / driver._bite)
			if coasting and not free and cap > 3 then
				brake = math.min(brake, 0.6)
			elseif outside > 0 then
				-- On grass a locked wheel steers nothing
				brake = math.min(brake, 0.3)
			end
		end
		if not driver._damage.assists then
			-- No ABS and no traction control: only as much pedal as the tires hold
			brake = math.min(brake, 0.7 * figures.brake * hold(driver, v) / driver._bite)
			throttle = math.min(throttle, 0.6)
		end
		if math.abs(slip) > 2 * SLIDE and v > 6 then
			throttle = math.min(throttle, 0.25)
		end
		throttle = math.clamp(throttle, 0, skill.throttle)
		if wish < 0.5 or speed < -0.5 then
			throttle, brake = 0, if coasting then 0.35 else 1
		end
	end

	driver._steer = approach(driver._steer, math.clamp(steer, -1, 1), STEER_RATE * dt)
	driver._throttle = approach(driver._throttle, math.clamp(throttle, 0, 1), PEDAL_RATE * dt)
	driver._brake = approach(driver._brake, math.clamp(brake, 0, 1), PEDAL_RATE * dt)
	controls.steer = driver._steer
	controls.throttle = if driver._brake > 0.05 then 0 else driver._throttle
	controls.brake = driver._brake
end

return table.freeze(Driver)
