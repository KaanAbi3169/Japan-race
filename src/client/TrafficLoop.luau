--!strict
--[[
	Traffic on this screen. Copies of the vehicles follow the snapshots of the server and are solid. Just before the
	own car touches one, the copy becomes a loose body with real mass, so the crash happens here without waiting for the
	server. The server then sends the wreck that everybody sees, and it takes the place of the copy.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local Footprint = require("@game/ReplicatedStorage/Redline/shared/Footprint")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local TrafficBody = require("@game/ReplicatedStorage/Redline/roblox/TrafficBody")
local TrafficCodec = require("@game/ReplicatedStorage/Redline/world/traffic/TrafficCodec")
local TrafficReport = require("@game/ReplicatedStorage/Redline/network/TrafficReport")
local TrafficView = require("@game/ReplicatedStorage/Redline/world/traffic/TrafficView")
local VehicleKinds = require("@game/ReplicatedStorage/Redline/world/traffic/VehicleKinds")

type Shown = { model: Model, kind: number, colour: number, frame: CFrame? }
type Struck = { model: Model, since: number }
type Fields = {
	_view: TrafficView.View,
	_folder: Folder,
	_report: RemoteEvent,
	_shown: { [number]: Shown },
	_struck: { [number]: Struck },
	_wrecks: { [number]: boolean }, -- ids whose wreck has arrived
	_clearUntil: number,
	_clearance: number, -- m around the own car without copies until then
	_pool: { [number]: { Model } }, -- by kind and colour
}

local TrafficLoop = {}
TrafficLoop.__index = TrafficLoop
export type TrafficLoop = typeof(setmetatable({} :: Fields, TrafficLoop))

local ANSWER = 2.5 -- s until a struck copy without a wreck is given back to the snapshots
local AHEAD = 0.05 -- s
local MARGIN = 0.1 -- m
local CLEAR_TIME = 0.8 -- s: snapshots from before the server made room are still on their way
local POOL = 4 -- spare models of one look

local function look(kind: number, colour: number): number
	return kind * 16 + colour
end

local function hide(self: TrafficLoop, id: number)
	local shown = self._shown[id]
	if not shown then
		return
	end
	self._shown[id] = nil
	local key = look(shown.kind, shown.colour)
	local pool = self._pool[key] or {}
	self._pool[key] = pool
	if #pool < POOL then
		shown.model.Parent = nil
		table.insert(pool, shown.model)
	else
		shown.model:Destroy()
	end
end

local function wreckArrived(self: TrafficLoop, wreck: Instance)
	local id = wreck:GetAttribute(Protocol.ATTRIBUTE_TRAFFIC)
	if type(id) ~= "number" or not wreck:IsA("Model") then
		return
	end
	self._wrecks[id] = true
	hide(self, id)
	local struck = self._struck[id]
	if not struck then
		return
	end
	self._struck[id] = nil
	local mine, root = struck.model.PrimaryPart, wreck.PrimaryPart
	if mine and root then
		wreck:PivotTo(struck.model:GetPivot())
		root.AssemblyLinearVelocity = mine.AssemblyLinearVelocity
		root.AssemblyAngularVelocity = mine.AssemblyAngularVelocity
	end
	struck.model:Destroy()
end

function TrafficLoop.new(snapshots: UnreliableRemoteEvent, report: RemoteEvent): TrafficLoop
	local folder = Instance.new("Folder")
	folder.Name = "TrafficCopies"
	folder.Parent = workspace
	local self = setmetatable(
		{
			_view = TrafficView.new(),
			_folder = folder,
			_report = report,
			_shown = {},
			_struck = {},
			_wrecks = {},
			_clearUntil = 0,
			_clearance = 0,
			_pool = {},
		} :: Fields,
		TrafficLoop
	)
	snapshots.OnClientEvent:Connect(function(payload: unknown)
		TrafficView.push(self._view, TrafficCodec.decode(payload))
	end)
	task.spawn(function()
		local wrecks = workspace:WaitForChild(Protocol.TRAFFIC_FOLDER)
		wrecks.ChildAdded:Connect(function(wreck)
			wreckArrived(self, wreck)
		end)
		wrecks.ChildRemoved:Connect(function(wreck)
			local id = wreck:GetAttribute(Protocol.ATTRIBUTE_TRAFFIC)
			if type(id) == "number" then
				self._wrecks[id] = nil
			end
		end)
		for _, wreck in wrecks:GetChildren() do
			wreckArrived(self, wreck)
		end
	end)
	return self
end

local function strike(self: TrafficLoop, item: TrafficView.Item, now: number)
	local shown = self._shown[item.id]
	self._shown[item.id] = nil
	local forward = Footprint.axes(item.heading)
	TrafficBody.release(shown.model, forward * item.speed)
	self._struck[item.id] = { model = shown.model, since = now }
	self._report:FireServer(TrafficReport.encode({ id = item.id, position = item.position, heading = item.heading }))
end

-- The own car was placed. The server has removed the traffic there, older snapshots still contain it.
function TrafficLoop.clear(self: TrafficLoop, radius: number)
	if radius > 0 then
		self._clearUntil, self._clearance = os.clock() + CLEAR_TIME, radius
	end
end

--[[
	Every frame before the physics step. root, size: the own car (width, height, length in m), nil while it is held.
]]
function TrafficLoop.update(
	self: TrafficLoop,
	sharedTime: number,
	dt: number,
	night: boolean,
	root: BasePart?,
	size: vector
)
	local view, now = self._view, os.clock()
	TrafficView.update(view, sharedTime)
	for _, id in view.removed do
		hide(self, id)
	end
	for id, struck in self._struck do
		if now - struck.since > ANSWER then
			struck.model:Destroy()
			self._struck[id] = nil
		end
	end

	local mine: Footprint.Footprint? = nil
	local velocity = vector.zero
	if root and not root.Anchored then
		local forward = root.CFrame.LookVector
		velocity = Convert.meters(root.AssemblyLinearVelocity)
		mine = {
			position = Convert.meters(root.Position),
			heading = math.atan2(-forward.X, -forward.Z),
			halfWidth = size.x / 2,
			halfLength = size.z / 2,
		}
	end
	for id, item in view.items do
		if self._struck[id] or self._wrecks[id] then
			continue
		end
		if
			root
			and now < self._clearUntil
			and vector.magnitude(item.position - Convert.meters(root.Position)) < self._clearance
		then
			hide(self, id)
			continue
		end
		local shown = self._shown[id]
		if shown and (shown.kind ~= item.kind or shown.colour ~= item.colour) then
			hide(self, id)
			shown = nil :: any
		end
		if not shown then
			local pool = self._pool[look(item.kind, item.colour)]
			local model = if pool and #pool > 0
				then table.remove(pool) :: Model
				else TrafficBody.new(item.kind, item.colour)
			model.Parent = self._folder
			local new: Shown = { model = model, kind = item.kind, colour = item.colour }
			shown = new
			self._shown[id] = new
		end
		local frame = TrafficBody.frame(item.kind, item.position, item.heading, item.pitch, item.roll)
		if frame ~= shown.frame then
			shown.model:PivotTo(frame)
			shown.frame = frame
		end
		TrafficBody.set(shown.model, item, dt, night)
		if mine and math.abs(item.position.y - mine.position.y) < 2.5 then
			local kind = VehicleKinds.KINDS[item.kind]
			local gap = item.position - mine.position
			local relative = velocity - Footprint.axes(item.heading) * item.speed
			local reach = kind.length + size.z + vector.magnitude(relative) * AHEAD
			if vector.magnitude(gap) < reach and vector.dot(gap, relative) > 0 then
				local soon = table.clone(mine)
				soon.position += relative * AHEAD
				local theirs: Footprint.Footprint = {
					position = item.position,
					heading = item.heading,
					halfWidth = kind.width / 2,
					halfLength = kind.length / 2,
				}
				if Footprint.touching(mine, theirs, MARGIN) or Footprint.touching(soon, theirs, MARGIN) then
					strike(self, item, now)
				end
			end
		end
	end
end

return table.freeze(TrafficLoop)
