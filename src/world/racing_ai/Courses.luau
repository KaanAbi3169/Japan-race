--!strict
--[[
	Ribbon and line of an event of src/race/Events.luau, built on first use and kept: they are the same for every race.
	This package lies below src/race, so it names only the fields it needs.
]]
local FirstDistrict = require("../roads/FirstDistrict")
local RacingLine = require("./RacingLine")
local Ribbon = require("./Ribbon")
local Routes = require("../roads/Routes")
local Track = require("../Track")
local World = require("../World")

export type Prepared = { ribbon: Ribbon.Ribbon, line: RacingLine.Line }
type Gate = { center: vector, forward: vector, halfWidth: number, height: number } -- as in src/race/Course.luau

local Courses = {}

local STRIP_BEHIND, STRIP_BEYOND = 20, 380 -- m of the drag strip before the line and after the finish

-- id, circuit and gates: of the event and its course.
function Courses.prepare(world: World.World, id: string, circuit: boolean, gates: { Gate }): Prepared
	local ribbon: Ribbon.Ribbon
	local net, layout = world.network, world.provingGround
	if net then
		local found = nil
		for _, plan in FirstDistrict.routes do
			if plan.id == id then
				found = plan
			end
		end
		assert(found, `no route {id}`)
		ribbon = Ribbon.fromRoute(net, Routes.build(net, found))
	elseif circuit then
		assert(layout, "a world without roads")
		local s = Track.locate(layout.track, gates[1].center)
		ribbon = Ribbon.fromTrack(layout.track, s)
	else
		local first, last = gates[1], gates[#gates]
		ribbon = Ribbon.strip(id, first.center, last.center, first.halfWidth, STRIP_BEHIND, STRIP_BEYOND)
	end
	return { ribbon = ribbon, line = RacingLine.build(ribbon) }
end

return table.freeze(Courses)
