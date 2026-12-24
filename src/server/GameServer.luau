--!strict
--[[
	Proving ground server: builds the track, gives every player one car, hands its simulation to
	the driver's client and checks what comes back. Players have no walking character here, so
	nothing can add mass to the car.

	Life cycle of a car: built anchored -> client reports Ready -> unanchored, network owner =
	driver -> validated at 10 Hz -> corrected / held on implausible motion -> removed on leave.
]]
local CarDamage = require("./CarDamage")
local ChassisBuilder = require("@game/ReplicatedStorage/Redline/roblox/ChassisBuilder")
local CollectionService = game:GetService("CollectionService")
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local DriverState = require("@game/ReplicatedStorage/Redline/network/DriverState")
local Layout = require("@game/ReplicatedStorage/Redline/world/ProvingGroundLayout")
local Log = require("@game/ReplicatedStorage/Redline/core/Log")
local MovementValidator = require("@game/ReplicatedStorage/Redline/network/MovementValidator")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local Players = game:GetService("Players")
local Protocol = require("@game/ReplicatedStorage/Redline/network/Protocol")
local RateLimiter = require("@game/ReplicatedStorage/Redline/network/RateLimiter")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local VehicleSpecs = require("@game/ReplicatedStorage/Redline/roblox/VehicleSpecs")
local WorldBuilder = require("@game/ReplicatedStorage/Redline/roblox/WorldBuilder")

local GameServer = {}

local VALIDATION_INTERVAL = 0.1
local HOLD_TIME = 3 -- s the server keeps a car after repeated violations

type Session = {
	player: Player,
	model: Model,
	root: BasePart,
	spec: PhysicsTypes.VehicleSpec,
	validator: MovementValidator.State,
	damage: CarDamage.CarDamage,
	released: boolean,
	heldUntil: number?,
	lastSequence: number?,
	stateLimiter: RateLimiter.Limiter,
	resetLimiter: RateLimiter.Limiter,
	impactLimiter: RateLimiter.Limiter,
}

local log = Log.new({
	level = "info",
	clock = os.clock,
	sink = function(entry)
		local line = `[{entry.scope}] {entry.message}`
		if entry.level == "warn" or entry.level == "error" then
			warn(line)
		else
			print(line)
		end
	end,
})

local sessions: { [Player]: Session } = {}

local function createRemotes(): { [string]: RemoteEvent | UnreliableRemoteEvent }
	local folder = Instance.new("Folder")
	folder.Name = Protocol.FOLDER
	local remotes: { [string]: RemoteEvent | UnreliableRemoteEvent } = {}
	for _, name in { Protocol.READY, Protocol.RESET, Protocol.CAR_PLACED, Protocol.IMPACT, Protocol.DAMAGE } do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		remotes[name] = remote
	end
	local state = Instance.new("UnreliableRemoteEvent")
	state.Name = Protocol.STATE
	state.Parent = folder
	remotes[Protocol.STATE] = state
	folder.Parent = ReplicatedStorage
	return remotes
end

function GameServer.start()
	local layout = Layout.generate()
	local remotes = createRemotes()
	local ready = remotes[Protocol.READY] :: RemoteEvent
	local reset = remotes[Protocol.RESET] :: RemoteEvent
	local placed = remotes[Protocol.CAR_PLACED] :: RemoteEvent
	local impact = remotes[Protocol.IMPACT] :: RemoteEvent
	local damage = remotes[Protocol.DAMAGE] :: RemoteEvent
	local driverState = remotes[Protocol.STATE] :: UnreliableRemoteEvent

	local vehicles = Instance.new("Folder")
	vehicles.Name = Protocol.VEHICLE_FOLDER
	vehicles.Parent = workspace

	-- Moves a car. Ownership is taken first so that the owner cannot overwrite the new pose.
	local function place(session: Session, frame: CFrame, reason: string, repair: boolean)
		local root, now = session.root, os.clock()
		if session.released then
			root:SetNetworkOwner(nil)
		end
		session.model:PivotTo(frame)
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		MovementValidator.expectTeleport(session.validator, Convert.meters(frame.Position), now)
		session.damage:placed(now, repair)
		if session.heldUntil then
			root.Anchored = true -- nobody computes the suspension meanwhile
		elseif session.released then
			root:SetNetworkOwner(session.player)
		end
		placed:FireClient(session.player, reason)
	end

	local function stationFrame(session: Session, index: number): CFrame
		local station = layout.stations[index]
		-- Several players on one station: next free place behind it (paddock: beside it).
		local position = station.position
		for offset = 0, 10 do
			local candidate = station.position + vector.create(0, 0, offset * 7)
			local free = true
			for _, other in sessions do
				local gap = Convert.meters(other.root.Position) - candidate
				if other ~= session and vector.magnitude(gap) < 6 then
					free = false
				end
			end
			if free then
				position = candidate
				break
			end
		end
		return ChassisBuilder.restFrame(session.spec, position, station.heading)
	end

	-- Same place, wheels down, keeping the heading.
	local function uprightFrame(session: Session): CFrame
		local trusted = session.validator.trusted or Convert.meters(session.root.Position)
		local look = session.root.CFrame.LookVector
		local heading = if math.abs(look.X) + math.abs(look.Z) > 0.1 then math.atan2(-look.X, -look.Z) else 0
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { session.model }
		params.RespectCanCollide = true
		local origin = Convert.studs(trusted + vector.create(0, 3, 0))
		local hit = workspace:Raycast(origin, Convert.studs(vector.create(0, -30, 0)), params)
		local ground = if hit then Convert.meters(hit.Position) else vector.create(trusted.x, 0, trusted.z)
		local frame = ChassisBuilder.restFrame(session.spec, ground, heading)
		if hit then
			-- Align with banked or sloped ground.
			local up = hit.Normal
			local right = frame.LookVector:Cross(up).Unit
			frame = CFrame.fromMatrix(
				hit.Position + up * Convert.studs(vector.create(0, session.spec.cgHeight + 0.02, 0)).Y,
				right,
				up
			)
		end
		return frame
	end

	local function addPlayer(player: Player)
		if sessions[player] then
			return
		end
		local id = VehicleSpecs.DEFAULT
		local spec = VehicleSpecs.get(id)
		if not spec then
			log:error("spawn", `vehicle "{id}" is missing from the catalogue`)
			return
		end
		local model = ChassisBuilder.build(spec)
		local root = model.PrimaryPart :: BasePart
		model:SetAttribute(Protocol.ATTRIBUTE_VEHICLE, id)
		model:SetAttribute(Protocol.ATTRIBUTE_OWNER, player.UserId)
		model.ModelStreamingMode = Enum.ModelStreamingMode.PersistentPerPlayer
		local now = os.clock()
		local session: Session = {
			player = player,
			model = model,
			root = root,
			spec = spec,
			validator = MovementValidator.new(MovementValidator.defaultLimits(MovementValidator.topSpeedBound(spec))),
			damage = CarDamage.new(model, root, spec, "full"),
			released = false,
			stateLimiter = RateLimiter.new(DriverState.SEND_RATE * 1.5, 10, now),
			resetLimiter = RateLimiter.new(0.5, 3, now),
			impactLimiter = RateLimiter.new(30, 30, now),
		}
		model:PivotTo(stationFrame(session, 1))
		sessions[player] = session
		model.Parent = vehicles
		model:AddPersistentPlayer(player)
		CollectionService:AddTag(model, Protocol.CAR_TAG)
		player.ReplicationFocus = root
	end

	local function removePlayer(player: Player)
		local session = sessions[player]
		sessions[player] = nil
		if session then
			session.model:Destroy()
		end
	end

	ready.OnServerEvent:Connect(function(player)
		local session = sessions[player]
		if not session or session.released then
			return
		end
		session.root.Anchored = false
		session.released = true
		local problems = ChassisBuilder.verify(session.model, session.spec)
		for _, problem in problems do
			log:warn("chassis", problem)
		end
		if #problems == 0 then
			log:info("chassis", `{session.spec.id}: mass, centre of mass and gravity match the spec`)
		end
		place(session, session.root.CFrame, "spawn", true)
		for _, other in sessions do
			damage:FireClient(player, other.model, other.damage.encoded)
		end
	end)

	reset.OnServerEvent:Connect(function(player, kind: unknown, index: unknown)
		local session = sessions[player]
		if not session or not session.released or session.heldUntil then
			return
		end
		local request = Protocol.parseReset(kind, index, #layout.stations)
		if not request or not RateLimiter.allow(session.resetLimiter, os.clock()) then
			return
		end
		if request.kind == "station" then
			-- Test track rule: every station starts with a repaired car.
			place(session, stationFrame(session, request.station), "reset", true)
		else
			place(session, uprightFrame(session), "reset", false)
		end
	end)

	impact.OnServerEvent:Connect(function(player, payload: unknown)
		local session = sessions[player]
		local now = os.clock()
		if session and session.released and RateLimiter.allow(session.impactLimiter, now) then
			session.damage:claim(payload, now)
		end
	end)

	driverState.OnServerEvent:Connect(function(player, payload: unknown)
		local session = sessions[player]
		if not session or not RateLimiter.allow(session.stateLimiter, os.clock()) then
			return
		end
		local state = DriverState.decode(payload)
		local last = session.lastSequence
		if not state or (last and not DriverState.isNewer(state.sequence, last)) then
			return
		end
		session.lastSequence = state.sequence
		session.damage:driverState(state)
		-- Attributes only replicate when the value changes, hence the coarse steps.
		session.model:SetAttribute(Protocol.ATTRIBUTE_STEER, math.round(state.steer * 20) / 20)
		session.model:SetAttribute(Protocol.ATTRIBUTE_BRAKE, state.brake > 0.05)
		session.model:SetAttribute(Protocol.ATTRIBUTE_LIGHTS, state.lights)
	end)

	local function react(session: Session, verdict: MovementValidator.Verdict, now: number)
		if verdict.action == "none" then
			return
		end
		log:warn(
			"movement",
			`{session.player.UserId}: {verdict.action} ({verdict.reason}, score {math.round(verdict.score * 10) / 10})`
		)
		if verdict.action == "watch" then
			return
		end
		if verdict.action == "hold" then
			session.heldUntil = now + HOLD_TIME
		end
		place(session, uprightFrame(session), "corrected", false)
	end

	local sinceValidation = 0
	RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()
		sinceValidation += dt
		local validate = sinceValidation >= VALIDATION_INTERVAL
		if validate then
			sinceValidation = 0
		end
		for player, session in sessions do
			if session.released and session.root.Parent then
				local changed = session.damage:step(now, dt)
				if changed then
					damage:FireAllClients(session.model, changed)
				end
				local held = session.heldUntil
				if held then
					if now >= held then
						session.heldUntil = nil
						session.root.Anchored = false
						MovementValidator.expectTeleport(session.validator, Convert.meters(session.root.Position), now)
						session.root:SetNetworkOwner(player)
						placed:FireClient(player, "released")
					end
				elseif validate then
					local root = session.root
					react(
						session,
						MovementValidator.sample(
							session.validator,
							Convert.meters(root.Position),
							Convert.meters(root.AssemblyLinearVelocity),
							now
						),
						now
					)
				end
			elseif session.released then
				-- Fell out of the world or was deleted: give the driver a new car.
				removePlayer(player)
				addPlayer(player)
			end
		end
	end)

	Players.PlayerRemoving:Connect(removePlayer)
	local started = os.clock()
	WorldBuilder.build(layout, workspace)
	log:info("world", `{#layout.primitives} parts in {math.round((os.clock() - started) * 1000)} ms`)
	Players.PlayerAdded:Connect(addPlayer)
	for _, player in Players:GetPlayers() do
		addPlayer(player)
	end
end

return table.freeze(GameServer)
