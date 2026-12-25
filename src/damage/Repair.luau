--!strict
--[[
	Workshop side: what is broken, what it takes, and putting it right.

	Price and labour of a job follow min(1, s / 0.6)^0.7 of its full amount for a severity s: above
	0.6 the part is replaced. The curve rises monotonically, is zero for zero damage, and is
	concave, so splitting a repair into partial ones never costs less than doing it at once.
	Replacing is all or nothing: half a new gearbox cannot be fitted.
	`costFactor` is a fraction of the car's value; the economy turns it into money.
]]
local DamageModel = require("./DamageModel")
local DamageTypes = require("./Types")
local Profile = require("./Profile")

type DamageState = DamageTypes.DamageState

local Repair = {}

export type JobKind =
	"body"
	| "paint"
	| "part"
	| "glass"
	| "light"
	| "mirror"
	| "component"
	| "coolant"
	| "frame"
	| "alignment"
	| "brake"
	| "damper"
	| "tire"
	| "hub"

export type Job = {
	id: string, -- stable, e.g. "component:radiator", "tire:3"
	kind: JobKind,
	index: number, -- zone, part, component or wheel index
	severity: number, -- 0..1
	replace: boolean, -- new parts needed
	parts: { string }, -- part ids to take from stock, empty when repairable
	labourMinutes: number,
	costFactor: number, -- fraction of the car's value, parts and materials
}

export type Bill = { costFactor: number, labourMinutes: number, jobs: { string } }

local REPLACE_AT = 0.6

-- { cost fraction, labour minutes } of a full replacement
local COMPONENT_COST: { { number } } = {
	{ 0.22, 720 }, -- engine
	{ 0.05, 180 }, -- turbo
	{ 0.015, 90 }, -- radiator
	{ 0.10, 420 }, -- gearbox
	{ 0.025, 300 }, -- clutch
	{ 0.03, 150 }, -- steering
	{ 0.03, 180 }, -- electronics
}
local PART_COST: { { number } } = {
	{ 0.012, 60 },
	{ 0.012, 60 },
	{ 0.015, 40 },
	{ 0.013, 40 },
	{ 0.018, 75 },
	{ 0.018, 75 },
	{ 0.008, 60 },
	{ 0.008, 60 },
	{ 0.010, 30 },
}

local function bodyCost(zone: number): (number, number)
	-- The six structural end zones and the sides are welded, the rest is panel work.
	if zone <= DamageTypes.Zone.sideRight then
		return 0.02, 240
	end
	return 0.008, 120
end

-- Every open job; empty when the car is as new (lifetime frame history does not count).
function Repair.estimate(state: DamageState): { Job }
	local jobs: { Job } = {}
	local function add(kind: JobKind, name: string, index: number, severity: number, cost: number, minutes: number)
		if not (severity > 0) then
			return
		end
		severity = math.min(severity, 1)
		local effort = math.min(1, severity / REPLACE_AT) ^ 0.7
		local replace = severity >= REPLACE_AT and kind ~= "paint" and kind ~= "alignment" and kind ~= "frame"
		local parts: { string } = {}
		if replace then
			table.insert(parts, `{kind}.{name}`)
		end
		table.insert(jobs, {
			id = `{kind}:{name}`,
			kind = kind,
			index = index,
			severity = severity,
			replace = replace,
			parts = parts,
			labourMinutes = minutes * effort,
			costFactor = cost * effort,
		})
	end

	add("frame", "chassis", 1, state.frame, 0.2, 1200)
	for i, crush in state.zones do
		local cost, minutes = bodyCost(i)
		add("body", DamageTypes.ZONES[i], i, crush / DamageModel.zoneCap(i), cost, minutes)
	end
	for i, loose in state.parts do
		add("part", DamageTypes.PARTS[i], i, loose, PART_COST[i][1], PART_COST[i][2])
	end
	for i, value in state.glass do
		add("glass", DamageTypes.GLASS[i], i, value, 0.01, 60)
	end
	for i, value in state.lights do
		add("light", DamageTypes.LIGHTS[i], i, value, 0.012, 25)
	end
	for i, value in state.mirrors do
		add("mirror", DamageTypes.MIRRORS[i], i, value, 0.005, 20)
	end
	for i, value in state.scratches do
		add("paint", DamageTypes.FACES[i], i, value, 0.008, 150)
	end
	for i, health in state.health do
		add("component", DamageTypes.COMPONENTS[i], i, 1 - health, COMPONENT_COST[i][1], COMPONENT_COST[i][2])
	end
	add("coolant", "system", 1, 1 - state.coolant, 0.001, 15)
	for i, wheel in state.wheels do
		local bent =
			math.max(math.abs(wheel.toe) / DamageTypes.MAX_TOE, math.abs(wheel.camber) / DamageTypes.MAX_CAMBER)
		local name = tostring(i)
		add("alignment", name, i, bent, 0.006, 60)
		add("brake", name, i, 1 - wheel.brake, 0.008, 45)
		add("damper", name, i, 1 - wheel.damper, 0.009, 60)
		add("tire", name, i, math.max(1 - wheel.inflation, wheel.leak / DamageTypes.MAX_LEAK), 0.005, 15)
		add("hub", name, i, 1 - wheel.attached, 0.02, 120)
	end
	return jobs
end

function Repair.total(jobs: { Job }): (number, number)
	local cost, minutes = 0, 0
	for _, job in jobs do
		cost += job.costFactor
		minutes += job.labourMinutes
	end
	return cost, minutes
end

-- Economic write-off: putting everything right costs more than the car is worth.
function Repair.isWriteOff(state: DamageState): boolean
	return (Repair.total(Repair.estimate(state))) > 1
end

local function repairBody(state: DamageState, profile: Profile.Profile, zone: number, remaining: number)
	state.zones[zone] *= remaining
	local unit = DamageTypes.DENT_LENGTH_UNIT
	for i = #state.dents, 1, -1 do
		local dent = state.dents[i]
		if DamageModel.dentZone(profile, dent) == zone then
			-- Rounded up: only finishing the panel removes the dent, not a series of tiny repairs.
			dent.depth = math.ceil(dent.depth * remaining / unit - 1e-6) * unit
			if dent.depth < unit then
				table.remove(state.dents, i)
			end
		end
	end
end

--[[
	Carries out jobs in place and returns the bill. `ids` nil = everything. `fraction` 0..1 does
	only part of the work and is billed accordingly; jobs that replace a part are skipped (and not
	billed) at fractions below 1. The returned bill names the jobs that were done.
]]
function Repair.apply(state: DamageState, profile: Profile.Profile, ids: { string }?, fraction: number?): Bill
	local f = fraction or 1
	f = if f == f then math.clamp(f, 0, 1) else 0
	local bill: Bill = { costFactor = 0, labourMinutes = 0, jobs = {} }
	if f == 0 then
		return bill
	end
	local wanted: { [string]: boolean }? = nil
	if ids then
		local set: { [string]: boolean } = {}
		for _, id in ids do
			if type(id) == "string" then -- client input may contain anything, NaN keys would raise
				set[id] = true
			end
		end
		wanted = set
	end
	local left = 1 - f
	local function heal(health: number): number
		return if f == 1 then 1 else 1 - (1 - health) * left
	end

	for _, job in Repair.estimate(state) do
		if (wanted and not wanted[job.id]) or (job.replace and f < 1) then
			continue
		end
		local i, kind = job.index, job.kind
		local wheel = state.wheels[i]
		if kind == "body" then
			repairBody(state, profile, i, left)
		elseif kind == "part" then
			state.parts[i] *= left
		elseif kind == "glass" then
			state.glass[i] *= left
		elseif kind == "light" then
			state.lights[i] *= left
		elseif kind == "mirror" then
			state.mirrors[i] *= left
		elseif kind == "paint" then
			state.scratches[i] *= left
		elseif kind == "component" then
			state.health[i] = heal(state.health[i])
		elseif kind == "coolant" then
			state.coolant = heal(state.coolant)
		elseif kind == "frame" then
			state.frame *= left -- frameHistory stays: the car remains an accident car
		elseif kind == "alignment" then
			wheel.toe *= left
			wheel.camber *= left
		elseif kind == "brake" then
			wheel.brake = heal(wheel.brake)
		elseif kind == "damper" then
			wheel.damper = heal(wheel.damper)
		elseif kind == "tire" then
			wheel.leak *= left
			wheel.inflation = heal(wheel.inflation)
		elseif kind == "hub" then
			wheel.attached = 1
		end
		bill.costFactor += job.costFactor * f
		bill.labourMinutes += job.labourMinutes * f
		table.insert(bill.jobs, job.id)
	end

	-- Rounding can assign a dent to a neighbouring panel; a straight body has no dents.
	local crushed = false
	for _, crush in state.zones do
		crushed = crushed or crush > 0
	end
	if not crushed then
		table.clear(state.dents)
	end
	return bill
end

Repair.EMERGENCY_HEALTH = 0.45

--[[
	Free roadside help: the car drives again, slowly and crookedly, and everything visible stays broken. It exists so
	that a wreck without money is never the end of a career. Returns false when the car needs no help.
]]
function Repair.emergency(state: DamageState): boolean
	local helped = false
	local function raise(list: any, key: any, floor: number)
		if list[key] < floor then
			list[key] = floor
			helped = true
		end
	end
	for i in state.health do
		raise(state.health, i, Repair.EMERGENCY_HEALTH)
	end
	raise(state, "coolant", Repair.EMERGENCY_HEALTH)
	for _, wheel in state.wheels do
		raise(wheel, "attached", 0.5) -- holds; the workshop still has to do the rest
		raise(wheel, "inflation", 0.8)
		raise(wheel, "brake", Repair.EMERGENCY_HEALTH)
		raise(wheel, "damper", Repair.EMERGENCY_HEALTH)
		if wheel.leak > 0 then
			wheel.leak, helped = 0, true
		end
		for _, angle in { "toe", "camber" } do
			local bent = (wheel :: any)[angle]
			if math.abs(bent) > 0.03 then
				(wheel :: any)[angle] = 0.03 * math.sign(bent)
				helped = true
			end
		end
	end
	return helped
end

return table.freeze(Repair)
