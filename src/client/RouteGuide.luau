--!strict
--[[
	Leads the driver to a place he chose on the map tab: streets for the small map and a line of text. Knows the ways
	to every station of the world; a race has priority over it.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Navigator = require("@game/ReplicatedStorage/Redline/world/Navigator")
local RoadTypes = require("@game/ReplicatedStorage/Redline/world/roads/RoadTypes")
local World = require("@game/ReplicatedStorage/Redline/world/World")

local RouteGuide = {}
RouteGuide.__index = RouteGuide

local INTERVAL = 0.5 -- s
local ARRIVED = 25 -- m

export type Place = { id: string, metres: number }
type Fields = {
	chosen: string?,
	target: vector?,
	edges: { number }?,
	_ways: { { id: string, navigator: Navigator.Navigator } },
	_advice: Navigator.Advice?,
	_since: number,
	_text: (key: string) -> string,
}
export type RouteGuide = typeof(setmetatable({} :: Fields, RouteGuide))

function RouteGuide.new(net: RoadTypes.Network, stations: { World.Station }, text: (key: string) -> string): RouteGuide
	local ways = {}
	for _, station in stations do
		local navigator = Navigator.new(net, station.position)
		if navigator then
			table.insert(ways, { id = station.id, navigator = navigator })
		end
	end
	return setmetatable({ _ways = ways, _since = 0, _text = text } :: Fields, RouteGuide)
end

local function ask(navigator: Navigator.Navigator, root: BasePart): Navigator.Advice?
	local forward = root.CFrame.LookVector
	return navigator:advise(Convert.meters(root.Position), math.atan2(-forward.X, -forward.Z))
end

-- All places with the distance by road, nearest first
function RouteGuide.places(self: RouteGuide, root: BasePart): { Place }
	local places: { Place } = {}
	for _, way in self._ways do
		local advice = ask(way.navigator, root)
		if advice then
			table.insert(places, { id = way.id, metres = advice.remaining })
		end
	end
	table.sort(places, function(a: Place, b: Place)
		return a.metres < b.metres
	end)
	return places
end

-- nil or the present place ends the guidance.
function RouteGuide.choose(self: RouteGuide, id: string?)
	self.chosen = if id ~= self.chosen then id else nil
	self.target, self.edges, self._advice = nil, nil, nil
	self._since = INTERVAL
end

-- Returns true once on arrival.
function RouteGuide.update(self: RouteGuide, root: BasePart, dt: number): boolean
	self._since += dt
	if not self.chosen or self._since < INTERVAL then
		return false
	end
	self._since = 0
	for _, way in self._ways do
		if way.id == self.chosen then
			local target = way.navigator.target
			local advice = ask(way.navigator, root)
			if vector.magnitude((Convert.meters(root.Position) - target) * vector.create(1, 0, 1)) < ARRIVED then
				RouteGuide.choose(self, nil)
				return true
			end
			self.target, self._advice = target, advice
			self.edges = if advice then advice.edges else nil
		end
	end
	return false
end

function RouteGuide.distance(metres: number): string
	return if metres < 950 then `{math.round(metres / 10) * 10} m` else string.format("%.1f km", metres / 1000)
end

function RouteGuide.line(self: RouteGuide): string
	local t = self._text
	if not self.chosen then
		return ""
	end
	local name, advice = t(`station.{self.chosen}`), self._advice
	if not advice then
		return name
	end
	local line = `{name} · {RouteGuide.distance(advice.remaining)}`
	if advice.turn == "turnaround" and advice.turnIn < 10 then
		return `{line} · {t("route.turnaround")}`
	elseif advice.turn then
		return `{line} · {RouteGuide.distance(advice.turnIn)}: {t(`route.{advice.turn}`)}`
	end
	return line
end

return table.freeze(RouteGuide)
