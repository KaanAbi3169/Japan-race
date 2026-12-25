--!strict
--[[
	The built town: plots, buildings and street furniture as primitives (pure, metres, deterministic).

	  local town = Town.generate(net, function(x, z) return Ground.height(ground, x, z) end)
	  town.primitives   for the builder; styles in Town.STYLES
	  town.buildings    one record per building: purpose, entrance, footprint, facade key, its range in `primitives`

	`height` is the terrain, about 0.35 m below the roads next to it. Groups: "barrier" = solid (bodies, garden walls,
	poles, pillars), "marking" = paving and bay lines lying on the terrain, "prop" = everything else.
]]
local Buildings = require("./Buildings")
local Kit = require("./Kit")
local Plots = require("./Plots")
local Primitives = require("../Primitives")
local RoadSurface = require("../roads/RoadSurface")
local RoadTypes = require("../roads/RoadTypes")
local Rng = require("../../core/Rng")

local Town = {}

export type Building = {
	id: string,
	use: Plots.Use,
	purpose: string,
	sign: string?, -- localisation key
	road: string,
	plot: Plots.Plot,
	floor: number, -- height of the ground floor
	entrance: vector, -- in front of the main door, at floor height
	doors: number, -- entrances that look at the street
	facing: vector,
	width: number, -- main body, m
	height: number,
	storeys: number,
	facade: string,
	first: number, -- indices in `primitives`
	last: number,
}
export type Town = {
	primitives: { Primitives.Primitive },
	buildings: { Building },
	plots: { Plots.Plot },
}

Town.STYLES = Kit.STYLES
Town.SIGHT = 160 -- m, no facade twice within this distance

local TRIES = 60
-- Plots come centre first, countryside last: when this many parts are used up, the remaining plots stay fields.
local BUILDING_PARTS = 5150
local POLE_SPACING, POLE_HEIGHT = 46, 9.4
local LAMP_SPACING, LAMP_HEIGHT = 46, 7.2
local VENDING = { "vending_red", "vending_white", "vending_blue" }

-- Utility poles stand on one side; main streets have lamps on the other, side streets carry small lamps on the poles.
type Line = { road: string, side: number, lamps: boolean }
local LINES: { Line } = {
	{ road = "station_street", side = -1, lamps = true },
	{ road = "station_avenue", side = 1, lamps = true },
	{ road = "upper_street", side = 1, lamps = true },
	{ road = "west_street", side = 1, lamps = true },
	{ road = "east_street", side = -1, lamps = true },
	{ road = "shrine_approach", side = -1, lamps = true },
	{ road = "market_street", side = 1, lamps = false },
	{ road = "street_west", side = -1, lamps = false },
	{ road = "middle_street", side = 1, lamps = false },
	{ road = "south_street", side = -1, lamps = false },
	{ road = "north_street", side = 1, lamps = false },
	{ road = "temple_lane", side = -1, lamps = false },
	{ road = "alley_west", side = 1, lamps = false },
	{ road = "alley_east", side = -1, lamps = false },
}

local function flat(v: vector): vector
	return vector.create(v.x, 0, v.z)
end

local function furniture(
	out: { Primitives.Primitive },
	net: RoadTypes.Network,
	site: Plots.Site,
	height: Plots.Height,
	mouths: { Plots.Rect }
)
	-- Middle of a pole at (s, side), or nil if something is in the way.
	local function place(road: RoadTypes.Road, side: number, s: number, offset: number): Kit.Kit?
		local left, right = RoadSurface.widths(road.surface, s)
		local at = RoadSurface.at(road.surface, s, side * ((if side < 0 then left else right) + offset))
		local center = RoadSurface.at(road.surface, s, 0)
		local facing = vector.normalize(flat(center - at))
		local rect: Plots.Rect = { x = at.x, z = at.z, rx = facing.z, rz = -facing.x, halfWidth = 0.2, halfDepth = 0.2 }
		if not Plots.isFree(site, rect, false, 0.25, 0.05) then
			return nil
		end
		for _, mouth in mouths do
			if math.abs(mouth.x - at.x) + math.abs(mouth.z - at.z) < 60 and Plots.overlap(rect, mouth, 0.1) then
				return nil
			end
		end
		return Kit.new(out, vector.create(at.x, height(at.x, at.z), at.z), facing)
	end
	-- Tries the wished place first, then up to 9 m on both sides of it.
	local function search(road: RoadTypes.Road, side: number, s: number, offset: number): (Kit.Kit?, number)
		for step = 0, 12 do
			local at = s + (step + 1) // 2 * (if step % 2 == 0 then 1.5 else -1.5)
			if at > 0 and at < road.alignment.length then
				local k = place(road, side, at, offset)
				if k then
					return k, at
				end
			end
		end
		return nil, s
	end

	for _, line in LINES do
		local road = net.roadById[line.road]
		if not road then
			continue
		end
		local previous: vector? = nil
		for s = 14, road.alignment.length - 6, POLE_SPACING do
			local k = search(road, line.side, s, 0.5)
			if not k then
				previous = nil
				continue
			end
			Kit.post(k, "utility_pole", 0, -0.8, 0, POLE_HEIGHT + 0.8, 0.3, "barrier")
			Kit.box(k, "steel", 0, POLE_HEIGHT - 0.75, -0.55, 0.1, 0.12, 1.6)
			if not line.lamps then
				Kit.box(k, "light_panel", 0, 5.2, -1.05, 0.22, 0.1, 0.6)
			end
			local top = Kit.point(k, 0, POLE_HEIGHT - 0.6, 0)
			local from = previous
			if from and vector.magnitude(top - from) < 1.45 * POLE_SPACING then
				for _, drop in if line.lamps then { 0, 1.9 } else { 0.9 } do
					local span = top - from
					local thick = if drop == 0 then 0.05 else 0.09
					local forward = vector.normalize(span)
					local up =
						vector.normalize(vector.create(0, 1, 0) - forward * vector.dot(vector.create(0, 1, 0), forward))
					table.insert(
						out,
						Primitives.newBox(
							"prop",
							"wire",
							(top + from) / 2 - vector.create(0, drop, 0),
							vector.create(thick, thick, vector.magnitude(span)),
							forward,
							up
						)
					)
				end
			end
			previous = top
		end
		if line.lamps then
			for s = 30, road.alignment.length - 10, LAMP_SPACING do
				local k = search(road, -line.side, s, 0.45)
				if k then
					Kit.post(k, "lamp_post", 0, -0.6, 0, LAMP_HEIGHT + 0.6, 0.16, "barrier")
					Kit.box(k, "lamp_post", 0, LAMP_HEIGHT - 0.06, -1.5, 0.1, 0.1, 1.6)
					Kit.box(k, "lamp", 0, LAMP_HEIGHT - 0.12, -2, 0.24, 0.1, 0.7)
				end
			end
		end
	end

	-- Large gate over the approach to the shrine; the race over the pass starts behind it.
	local road = net.roadById.shrine_approach
	if road then
		local half = select(2, RoadSurface.widths(road.surface, 0))
		for s = 26, road.alignment.length - 20 do
			local a, b = place(road, -1, s, 1.25), place(road, 1, s, 1.25)
			if a and b then
				local center = RoadSurface.at(road.surface, s, 0)
				local ahead = RoadSurface.at(road.surface, s + 1, 0)
				local k = Kit.new(out, center, vector.normalize(flat(center - ahead)))
				Buildings.gate(k, 0, 0, 0, 2 * (half + 1.25), 6.6, 0.62)
				break
			end
		end
	end
end

-- Platform beside the track opposite the station building, parallel to the railway.
local function platform(out: { Primitives.Primitive }, net: RoadTypes.Network, plots: { Plots.Plot }, site: Plots.Site)
	for _, corridor in net.corridors do
		if corridor.kind ~= "rail" then
			continue
		end
		for _, plot in plots do
			if plot.use ~= "station" then
				continue
			end
			local rail = corridor.y0
			local best, bx, bz, dx, dz = math.huge, 0, 0, 1, 0
			local xs, zs = corridor.alignment.xs, corridor.alignment.zs
			for i = 2, #xs do
				local d = (xs[i] - plot.rect.x) ^ 2 + (zs[i] - plot.rect.z) ^ 2
				if d < best then
					best, bx, bz = d, xs[i], zs[i]
					dx, dz = xs[i] - xs[i - 1], zs[i] - zs[i - 1]
				end
			end
			local along = vector.normalize(vector.create(dx, 0, dz))
			local towards = vector.cross(along, vector.create(0, 1, 0)) -- away from the track, to the station
			if vector.dot(towards, plot.front - vector.create(bx, plot.front.y, bz)) < 0 then
				towards = -towards
			end
			-- The platform looks at the track: local z grows away from it. Edge just outside the reserved strip.
			local origin = vector.create(bx, rail, bz) + towards * (corridor.halfWidth + 0.05)
			local k = Kit.new(out, origin, -towards)
			local length, width = 84, 3.6
			table.insert(site.taken, {
				x = origin.x + towards.x * width / 2,
				z = origin.z + towards.z * width / 2,
				rx = k.right.x,
				rz = k.right.z,
				halfWidth = length / 2,
				halfDepth = width / 2,
			})
			Kit.box(k, "platform", 0, -1.6, 0, length, 2.7, width, "barrier")
			Kit.box(k, "line_yellow", 0, 1.1, 0.7, length, 0.05, 0.3, "marking")
			Kit.box(k, "roof_sheet_green", 0, 4.1, 0.3, 36, 0.18, 3.1)
			for x = -15, 15, 10 do
				Kit.box(k, "steel", x, 1.1, 2.4, 0.18, 3, 0.18)
			end
			for _, x in { -9, 9 } do
				Kit.box(k, "timber", x, 1.5, 2.6, 3, 0.1, 0.45)
			end
			Kit.box(k, "sign_blue", 0, 2.1, 3.2, 3.2, 0.9, 0.1, "prop", "sign.station")
			Kit.box(k, "rail_bar", 0, 1.1, 3.45, length, 1, 0.08)
			Kit.box(k, "step", 0, -1.6, 3.6, 3, 2.1, 1)
			return
		end
	end
end

function Town.generate(net: RoadTypes.Network, height: Plots.Height, seed: number?): Town
	local plots, site = Plots.generate(net, height, seed)
	local root = Rng.new(seed or Plots.DEFAULT_SEED):fork("town")
	local out: { Primitives.Primitive } = {}
	local buildings: { Building } = {}
	local designs: { Buildings.Design } = {}
	local mouths: { Plots.Rect } = {}

	for _, plot in plots do
		if #out > BUILDING_PARTS then
			break
		end
		if plot.use == "vacant" then
			if plot.zone ~= "rural" and plot.index % 2 == 0 then
				Buildings.emptyLot(out, plot, height)
			end
			continue
		end
		local rng = root:fork(`plot {plot.index}`)
		-- Draw until nothing nearby looks alike. Penalty 0 is the rule; otherwise the best draw wins.
		local best: Buildings.Design? = nil
		local bestPenalty = math.huge
		for _ = 1, TRIES do
			local design = Buildings.design(plot, rng)
			local penalty = 0
			for i, other in designs do
				if other.use ~= design.use then
					continue
				end
				local distance = vector.magnitude(buildings[i].plot.front - plot.front)
				if distance < Town.SIGHT and other.facade == design.facade then
					penalty += 100
				end
				if distance < 70 and other.storeys == design.storeys and other.wall == design.wall then
					if other.form == design.form or other.roof == design.roof then
						penalty += 20
					else
						penalty += 4
					end
				end
				if distance < 26 and other.wall == design.wall then
					penalty += 5
				end
				if design.sign and distance < 220 and other.sign == design.sign and design.use == "shop" then
					penalty += 1
				end
			end
			if penalty < bestPenalty then
				best, bestPenalty = design, penalty
			end
			if penalty == 0 then
				break
			end
		end
		local design = best :: Buildings.Design
		local first = #out + 1
		local result, floor = Buildings.emit(out, plot, design, rng, height)

		-- Vending machines in front of shops, flats and car parks, never in front of a door
		local chance = if plot.use == "parking" then 0.7 elseif design.front == "shutter" then 0.5 else 0
		if rng:next() < chance then
			local k = Kit.new(out, vector.create(plot.front.x, floor, plot.front.z), plot.facing)
			if plot.use == "parking" then
				local x = -design.mirror * (plot.width / 2 - 0.9)
				local p = Kit.point(k, x, 0, 1)
				Buildings.vending(k, rng:pick(VENDING), x, height(p.x, p.z) - floor, 0.7)
			else
				local x = -design.mirror * (result.width / 2 - 1)
				Buildings.vending(k, rng:pick(VENDING), x, -0.02, if result.width > 7 then 0.05 else 0.05)
			end
		end
		table.insert(designs, design)
		table.insert(buildings, {
			id = `{plot.road}_{plot.index}`,
			use = plot.use,
			purpose = design.purpose,
			sign = design.sign,
			road = plot.road,
			plot = plot,
			floor = floor,
			entrance = result.entrance,
			doors = result.doors,
			facing = plot.facing,
			width = result.width,
			height = result.height,
			storeys = design.storeys,
			facade = design.facade,
			first = first,
			last = #out,
		})
		-- Poles stay clear of the door, and of the whole frontage where cars drive in.
		local r = plot.right
		local across = if result.mouth then plot.front else plot.front + r * vector.dot(result.entrance - plot.front, r)
		local reach = plot.toPavement
		table.insert(mouths, {
			x = across.x + plot.facing.x * reach / 2,
			z = across.z + plot.facing.z * reach / 2,
			rx = r.x,
			rz = r.z,
			halfWidth = if result.mouth then plot.width / 2 - 0.4 else 0.8,
			halfDepth = reach / 2,
		})
	end
	platform(out, net, plots, site)
	furniture(out, net, site, height, mouths)
	return { primitives = out, buildings = buildings, plots = plots }
end

return table.freeze(Town)
