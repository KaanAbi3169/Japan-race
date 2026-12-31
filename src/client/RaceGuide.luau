--!strict
--[[
	Shows the race the server runs: a line of text for the display and a neon frame at the next gate. The frame
	exists only here and is invisible to the simulation.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Director = require("@game/ReplicatedStorage/Redline/race/Director")
local Events = require("@game/ReplicatedStorage/Redline/race/Events")
local MenuRows = require("./MenuRows")

local RaceGuide = {}
RaceGuide.__index = RaceGuide

local GATE_HEIGHT, POST = 6, 0.4 -- m
local GO_TIME, RESULT_TIME = 1.5, 10 -- s
local AMBER = Color3.fromRGB(240, 172, 44)

type Fields = {
	event: string?, -- the player waits for it or drives in it
	_events: { [string]: Events.Event },
	_message: Director.Message?,
	_until: number, -- os.clock() of the start, of green or of the end of the display
	_folder: Folder,
	_posts: { Part },
	target: vector?, -- the gate shown
	_text: (key: string) -> string,
}
export type RaceGuide = typeof(setmetatable({} :: Fields, RaceGuide))

function RaceGuide.new(events: { Events.Event }, text: (key: string) -> string): RaceGuide
	local folder = Instance.new("Folder")
	folder.Name = "RaceGate"
	folder.Parent = workspace
	local posts: { Part } = {}
	for i = 1, 3 do
		local part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Material = Enum.Material.Neon
		part.Color = AMBER
		part.Transparency = 1
		part.Parent = folder
		posts[i] = part
	end
	local byId: { [string]: Events.Event } = {}
	for _, event in events do
		byId[event.id] = event
	end
	return setmetatable(
		{
			_events = byId,
			_until = 0,
			_folder = folder,
			_posts = posts,
			_text = text,
		} :: Fields,
		RaceGuide
	)
end

local function show(self: RaceGuide, number: number?)
	local event = if self.event then self._events[self.event] else nil
	local gate = if event and number then event.course.gates[number] else nil
	self.target = if gate then gate.center else nil
	for _, part in self._posts do
		part.Transparency = if gate then 0.25 else 1
	end
	if not gate then
		return
	end
	local right = vector.cross(gate.forward, vector.create(0, 1, 0))
	local frame = CFrame.lookAlong(Convert.studs(gate.center), Convert.toVector3(gate.forward))
	local up = vector.create(0, GATE_HEIGHT / 2, 0)
	for i, side in { -1, 1 } do
		self._posts[i].Size = Convert.studs(vector.create(POST, GATE_HEIGHT, POST))
		self._posts[i].CFrame = frame.Rotation + Convert.studs(gate.center + right * (gate.halfWidth * side) + up)
	end
	self._posts[3].Size = Convert.studs(vector.create(gate.halfWidth * 2, POST, POST))
	self._posts[3].CFrame = frame.Rotation + Convert.studs(gate.center + up * 2)
end

-- Returns a text for a short notice, if there is something to say.
function RaceGuide.receive(self: RaceGuide, message: Director.Message): string?
	local now = os.clock()
	if message.phase == "refused" then
		return MenuRows.refusal(message.code, self._text)
	elseif message.phase == "left" then
		self.event, self._message = nil, nil
		show(self, nil)
		return if message.code then MenuRows.refusal(message.code, self._text) else self._text("race.left")
	end
	self._message = message
	if message.phase == "result" then
		self.event = nil
		self._until = now + RESULT_TIME
		show(self, nil)
		return nil
	end
	self.event = message.event
	if message.phase == "lobby" then
		self._until = now + message.startsIn
	elseif message.phase == "grid" then
		self._until = now + message.greenIn
		show(self, 1)
	elseif message.phase == "racing" then
		if message.status == "racing" then
			show(self, message.gate)
		else
			self.event = nil -- finished: free to do something else
			show(self, nil)
		end
	end
	return nil
end

-- Streets of the race he waits for or drives in
function RaceGuide.edges(self: RaceGuide): { number }?
	local event = if self.event then self._events[self.event] else nil
	return if event then event.streets else nil
end

local function clock(seconds: number): string
	return string.format("%d:%05.2f", seconds // 60, seconds % 60)
end

-- Line for the display, "" = nothing.
function RaceGuide.line(self: RaceGuide): string
	local message, t, now = self._message, self._text, os.clock()
	if not message or message.phase == "left" or message.phase == "refused" then
		return ""
	end
	local rest = self._until - now
	local name = t(`event.{message.event}`)
	if message.phase == "lobby" then
		return `{name} · {t("race.starts_in")} {math.max(0, math.ceil(rest))} s · {t("race.drivers")}: {message.entrants}`
	elseif message.phase == "grid" then
		return if rest > 0 then `{name} · {math.ceil(rest)}` else t("race.go")
	elseif message.phase == "racing" then
		if message.status ~= "racing" then
			return `{t(`race.{message.status}`)} · {t("race.waiting")}`
		elseif now < self._until + GO_TIME then
			return t("race.go")
		elseif message.missed then
			return t("race.missed")
		end
		local event = self._events[message.event]
		local gates = if event then #event.course.gates else 0
		return `{t("race.place")} {message.place}/{message.field} · {t("race.gate")} {message.gate}/{gates} · {clock(
			now - self._until
		)}`
	end
	if rest <= 0 then
		return ""
	elseif message.status ~= "finished" then
		return `{name} · {t(`race.{message.status}`)}`
	end
	return `{name} · {t("race.place")} {message.place}/{message.field} · {clock(message.time or 0)} · +{MenuRows.yen(
		message.reward
	)}`
end

return RaceGuide
