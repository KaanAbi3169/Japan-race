--!strict
--[[
	Angles of the moving parts of a cockpit (steering wheel, needles, pedals) from the values of the own car,
	and the damping of the needles and pedals. The table comes from the mesh manifest (ARCHITECTURE.md section 6).
	Pure: usable in the CLI tests.
]]
local Cockpit = {}
Cockpit.__index = Cockpit

-- rad at the steering wheel per rad at the front wheels. The vehicle data has no steering ratio.
Cockpit.STEERING_RATIO = 12
-- 1/s. A needle or pedal has covered 63 % of a jump after 1 / RATE seconds. The steering wheel is not damped.
Cockpit.RATE = 18

export type Entry = {
	part: string,
	source: string, -- rpm, speed, boost, coolant, throttle, brake, clutch, steer
	axis: { number }, -- unit, body frame
	rest: number, -- rad at the value `zero`
	stop: number, -- rad at the value `full`; for `steer` only its sign counts (-1 = clockwise for the driver when turning right)
	zero: number,
	full: number,
}

export type Values = {
	rpm: number,
	speed: number, -- km/h
	boost: number, -- bar
	coolant: number, -- degC
	throttle: number, -- 0..1
	brake: number,
	clutch: number,
	steer: number, -- rad at the front wheels, + right
}

export type Telemetry = {
	rpm: number,
	speed: number, -- m/s, signed
	boost: number,
	engineTemperature: number,
	throttle: number,
	brake: number,
	steerAngle: number,
}

type Fields = {
	entries: { Entry },
	angles: { number }, -- rad, same order as entries
	_fresh: boolean, -- the next values are shown at once
}
export type Cockpit = typeof(setmetatable({} :: Fields, Cockpit))

-- clutch: the pedal is not part of the telemetry, it comes from the controls.
function Cockpit.values(telemetry: Telemetry, clutch: number): Values
	return {
		rpm = telemetry.rpm,
		speed = math.abs(telemetry.speed) * 3.6,
		boost = telemetry.boost,
		coolant = telemetry.engineTemperature,
		throttle = telemetry.throttle,
		brake = telemetry.brake,
		clutch = clutch,
		steer = telemetry.steerAngle,
	}
end

function Cockpit.angle(entry: Entry, value: number): number
	if entry.source == "steer" then
		return entry.rest + entry.stop * value * Cockpit.STEERING_RATIO
	end
	local share = math.clamp((value - entry.zero) / (entry.full - entry.zero), 0, 1)
	return entry.rest + (entry.stop - entry.rest) * share
end

function Cockpit.new(entries: { Entry }): Cockpit
	local angles = {}
	for i, entry in entries do
		angles[i] = entry.rest
	end
	return setmetatable({ entries = entries, angles = angles, _fresh = true } :: Fields, Cockpit)
end

-- After a respawn: nothing sweeps from where it was.
function Cockpit.reset(self: Cockpit)
	self._fresh = true
end

--[[
	values: what the car does now; nil = everything at rest. Returns true if an angle changed.
]]
function Cockpit.step(self: Cockpit, values: Values?, dt: number): boolean
	local changed = false
	local blend = 1 - math.exp(-Cockpit.RATE * math.max(dt, 0))
	for i, entry in self.entries do
		local target = entry.rest
		if values then
			local value = (values :: any)[entry.source] :: number?
			if value and value == value then
				target = Cockpit.angle(entry, value)
			end
		end
		local angle = self.angles[i]
		local next = target
		if values and not self._fresh and entry.source ~= "steer" then
			next = angle + (target - angle) * blend
		end
		if next ~= angle then
			self.angles[i] = next
			changed = true
		end
	end
	self._fresh = values == nil
	return changed
end

return Cockpit
