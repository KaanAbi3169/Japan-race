--!strict
--[[
	Where the service of the first district stands: places units come from and go back to, and speed cameras. Data by
	node: `from` = the node a street leaves, `to` = the next node on it, m after the junction area. All fictional.
]]
local EmergencyTypes = require("./EmergencyTypes")
local Streets = require("./Streets")

type Place = { from: string, to: string, along: number }

local STATIONS: { Place } = {
	{ from = "west_station", to = "alley_station", along = 30 },
	{ from = "bypass_north_east", to = "east_foothill", along = 60 },
	{ from = "river_west", to = "bypass_north_west", along = 60 },
	{ from = "bypass_east", to = "bypass_centre", along = 60 },
	{ from = "summit", to = "bypass_north_east", along = 120 },
}
local CAMERAS: { Place } = {
	{ from = "bypass_centre", to = "bypass_east", along = 160 },
	{ from = "bypass_west", to = "yard_gate", along = 90 },
	{ from = "shrine", to = "north_foothill", along = 90 },
	{ from = "river_landing", to = "river_crossing", along = 700 },
}

local FirstDistrictPosts = {}

local function resolve(streets: Streets.Streets, place: Place): EmergencyTypes.Post
	local net = streets.graph.net
	for _, way in streets.list do
		local edge = net.edges[way.edge]
		local start = if way.index % 2 == 0 then edge.from else edge.to
		if net.nodes[start].id == place.from and net.nodes[way.node].id == place.to then
			local position, heading = Streets.place(streets, { way = way.index, along = place.along })
			return { position = position, heading = heading }
		end
	end
	error(`no street from {place.from} to {place.to}`)
end

function FirstDistrictPosts.stations(streets: Streets.Streets): { EmergencyTypes.Post }
	local list: { EmergencyTypes.Post } = {}
	for _, place in STATIONS do
		table.insert(list, resolve(streets, place))
	end
	return list
end

function FirstDistrictPosts.cameras(streets: Streets.Streets): { EmergencyTypes.Post }
	local list: { EmergencyTypes.Post } = {}
	for _, place in CAMERAS do
		table.insert(list, resolve(streets, place))
	end
	return list
end

return table.freeze(FirstDistrictPosts)
