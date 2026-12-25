--!strict
--[[
	The races on the proving ground. Prize and reference time depend on the rating of the car, so a slow car earns
	fairly in its own right and a faster one earns more. Also in a mixed field everybody is paid by the own rating;
	otherwise a friend with a fast car would multiply the prize of a slow one.
]]
local Course = require("./Course")
local Layout = require("../world/ProvingGroundLayout")
local Performance = require("../vehicles/Performance")
local Rewards = require("./Rewards")
local Track = require("../world/Track")

export type Place = { position: vector, heading: number } -- centre of the car on the road
export type Event = {
	id: string,
	course: Course.Course,
	laps: number,
	timeLimit: number, -- s after green
	grid: { Place },
	classes: { [string]: Rewards.Event }, -- by rating
}

local Events = {}

local RATINGS: { Performance.Rating } = { "E", "D", "C", "B", "A", "S", "X" }
-- About 3 % slower than the simulated full-throttle run of a typical car of the rating
local QUARTER_TIME = { 19.6, 18.1, 16.4, 14.7, 12.9, 11.8, 10.9 }
local LAP_TIME = { 100, 91, 78, 67, 59, 56, 51 }
local PURSE = { 60000, 90000, 130000, 180000, 250000, 350000, 500000 } -- yen
local START_AT = 220 -- m along the oval; the straight is long enough for the grid behind it
local ROW = 9 -- m

local function classes(times: { number }, share: number): { [string]: Rewards.Event }
	local out: { [string]: Rewards.Event } = {}
	for i, rating in RATINGS do
		out[rating] = { purse = PURSE[i] * share, referenceTime = times[i] }
	end
	return out
end

function Events.list(layout: Layout.Layout): { Event }
	local strip = layout.elementById.dragstrip.rect
	local middle, startZ = (strip.x0 + strip.x1) / 2, Layout.DRAG_START_Z
	local function line(z: number): Course.Gate
		return {
			center = vector.create(middle, 0, z),
			forward = vector.create(0, 0, -1),
			halfWidth = (strip.x1 - strip.x0) / 2,
			height = 8,
		}
	end
	-- The gates on the way make "drove at least half of it" mean something.
	local quarters: { Course.Gate } = {}
	for i = 0, 4 do
		table.insert(quarters, line(startZ - Layout.QUARTER_MILE * i / 4))
	end
	local lanes: { Place } = {}
	for _, x in { -2, 2, -6, 6 } do
		table.insert(lanes, { position = vector.create(middle + x, 0, startZ + 3.5), heading = 0 })
	end

	local track = layout.track
	local grid: { Place } = {}
	for i = 0, 7 do
		local s = START_AT - 5 - ROW * (i // 2) - (if i % 2 == 1 then ROW / 2 else 0)
		local u = track.width * (if i % 2 == 0 then 0.3 else 0.7)
		table.insert(grid, { position = Track.point(track, s, u), heading = (Track.state(track, s)) })
	end
	return {
		{
			id = "quarter_mile",
			course = Course.new("quarter_mile", false, quarters),
			laps = 1,
			timeLimit = 60,
			grid = lanes,
			classes = classes(QUARTER_TIME, 0.5),
		},
		{
			id = "oval_lap",
			course = Course.fromTrack(track, 16, START_AT),
			laps = 1,
			timeLimit = 240,
			grid = grid,
			classes = classes(LAP_TIME, 1),
		},
	}
end

return table.freeze(Events)
