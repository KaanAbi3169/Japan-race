--!nonstrict
--[[
	Headless stand-in, NOT Roblox: one server and any number of clients in simulated time (60 frames per second unless `dt` is changed).
	Frame of a client: network, input, render steps, PreSimulation, physics, PostSimulation, Heartbeat, task.wait.
]]
local Network = require("./Network")
local Peer = require("./Peer")
local Physics = require("./Physics")
local Services = require("./Services")

local Rig = {}
Rig.__index = Rig

function Rig.new(place: any): any
	Peer.setup(place)
	Services.setup(place)
	local clock = { t = 0, frame = 0 }
	local server = Peer.new(place, {
		name = "server",
		isServer = true,
		clock = clock,
		offset = 5000,
		physics = Physics.new(place.G),
	})
	local self = setmetatable({ place = place, clock = clock, server = server, clients = {}, dt = 1 / 60 }, Rig)
	self.network = Network.new(clock, server)
	server.network = self.network
	return self
end

local function runScripts(peer: any, container: any)
	Peer.walk(container, function(item)
		local class = item._i.class
		if class == "Script" or class == "LocalScript" then
			peer:resume(coroutine.create(function()
				peer:execute(item)
			end))
		end
	end)
	peer:flush()
end

function Rig.startServer(self: any)
	self.server.loaded = true
	runScripts(self.server, self.server:service("ServerScriptService"))
end

-- config: locale, input ("Touch" | "KeyboardAndMouse" | "Gamepad"), viewport, insets, reducedMotion, mesh, meshes
function Rig.join(self: any, name: string, userId: number, config: any): any
	local peer = Peer.new(self.place, {
		name = name,
		isServer = false,
		clock = self.clock,
		offset = 100 * userId,
		config = config,
		physics = Physics.new(self.place.G),
	})
	peer.physics.terrain = self.server.physics.terrain
	local _ = peer.workspace.Terrain
	local client = self.network:join(peer, userId)
	client.name = name
	local function makePlayer(owner: any): any
		local player = owner:create("Player")
		player._i.props.Name = name
		player._i.props.UserId = userId
		player._i.props.GameplayPaused = false -- see Streaming.luau
		player._i.props.LocaleId = config.locale or "en-us"
		player._i.id = 1e9 + userId
		owner.byId[player._i.id] = player
		return player
	end
	-- client side
	local player = makePlayer(peer)
	peer:setParent(player, peer:service("Players"))
	peer.localPlayer = player
	for _, class in { "PlayerGui", "PlayerScripts" } do
		local child = peer:create(class)
		child._i.props.Name = class
		peer:setParent(child, player)
	end
	if config.meshes then
		config.meshes(peer)
	end
	-- server side
	client.player = makePlayer(self.server)
	self.server:setParent(client.player, self.server:service("Players"))
	Peer.notify(self.server:service("Players"), "PlayerAdded", client.player)
	client.config = config
	table.insert(self.clients, client)
	peer:resume(coroutine.create(function()
		-- LocalScripts start before the place has arrived completely.
		local source = peer:service("StarterPlayer").StarterPlayerScripts
		for _, child in source._i.children do
			peer:setParent(peer:clone(child), player.PlayerScripts)
		end
		runScripts(peer, player.PlayerScripts)
	end))
	return client
end

function Rig.leave(self: any, client: any)
	table.remove(self.clients, assert(table.find(self.clients, client)))
	Peer.notify(self.server:service("Players"), "PlayerRemoving", client.player)
	self.server:flush()
	self.server:destroy(client.player)
	self.network:leave(client)
	self.server:flush()
end

-- The server shuts down: runs what BindToClose collected, for at most 30 s.
function Rig.close(self: any): number
	local open = 0
	for _, callback in self.server.closing or {} do
		open += 1
		self.server:resume(coroutine.create(function()
			callback()
			open -= 1
		end))
	end
	return self:run(30, function()
		return open == 0
	end)
end

function Rig.frame(self: any)
	local clock, dt = self.clock, self.dt
	clock.t += dt
	clock.frame += 1
	for _, client in self.clients do
		local peer = client.peer
		self.network:deliverDown(client, dt)
		if not peer.loaded and clock.t >= client.ready then
			peer.loaded = true
			Peer.notify(peer.game, "Loaded")
			peer:flush()
		end
		if client.input then
			client.input(client)
			peer:flush()
		end
		local steps = {}
		for _, step in peer.renderSteps do
			table.insert(steps, step)
		end
		table.sort(steps, function(a, b)
			return a.priority < b.priority
		end)
		for _, step in steps do
			peer:resume(coroutine.create(step.callback), dt)
		end
		peer:phase("RunService", "PreRender", dt)
		peer:phase("RunService", "RenderStepped", dt)
		self:simulate(peer)
	end
	self.network:deliverUp()
	self:simulate(self.server)
	self.network:motion()
end

function Rig.simulate(self: any, peer: any)
	local dt = self.dt
	peer:phase("RunService", "PreSimulation", dt)
	peer:phase("RunService", "Stepped", self.clock.t, dt)
	peer.physics:simulate(function(a)
		return a.root ~= peer.paused and Services.mine(peer, a.root)
	end, peer.workspace.Gravity, dt)
	if peer.isServer then
		for i in peer.physics.loose do
			if Physics.value(i, "CFrame")._p.y < peer.workspace.FallenPartsDestroyHeight then
				peer:destroy(i.instance)
			end
		end
	end
	peer:phase("RunService", "PostSimulation", dt)
	peer:phase("RunService", "Heartbeat", dt)
	peer:wake()
end

function Rig.run(self: any, seconds: number, each: ((number) -> boolean?)?): number
	local started = self.clock.t
	while self.clock.t - started < seconds - 1e-9 do
		self:frame()
		if each and each(self.clock.t - started) then
			break
		end
	end
	return self.clock.t - started
end

-- Car of a client as the given peer sees it: { p (m), v (m/s), ahead, right, up, spin, speed } or nil
function Rig.car(self: any, client: any, peer: any?): any
	local on = peer or client.peer
	for _, model in on.tagged.RedlineCar or {} do
		if model:GetAttribute("OwnerUserId") == client.userId and model.PrimaryPart then
			local root = model.PrimaryPart
			local cf = root.CFrame
			local v = root.AssemblyLinearVelocity * 0.28
			return {
				model = model,
				root = root,
				p = cf.Position * 0.28,
				v = v,
				ahead = cf.LookVector,
				right = cf.RightVector,
				up = cf.UpVector,
				spin = root.AssemblyAngularVelocity,
				speed = vector.dot(v, cf.LookVector),
			}
		end
	end
	return nil
end

return Rig
