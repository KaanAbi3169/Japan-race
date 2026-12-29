--!nonstrict
--[[
	Headless stand-in, NOT Roblox: instance streaming as create.roblox.com/docs/workspace/streaming describes it. Terrain
	reaches a client region by region, near the replication focus and requested places first, at `rate` regions per
	second; far regions are removed again (StreamOutBehavior.Opportunistic). Outside of what has arrived the focus is
	paused (PauseOutsideLoadedArea). Regions of 256 studs, the rate and the margin of removal are assumptions of this
	model. Parts come with the join (all solid ones are persistent); `Network.lateArea` holds one model back.
]]
local Peer = require("./Peer")
local Physics = require("./Physics")
local Terrain = require("./Terrain")

local Streaming = {}

local REGION = 256 -- studs
local OUT = 1.25 -- of the target radius

-- Flat distance from a point to the square of a region
local function distance(cx: number, cz: number, p: vector): number
	local dx = math.max(cx * REGION - p.x, 0, p.x - (cx + 1) * REGION)
	local dz = math.max(cz * REGION - p.z, 0, p.z - (cz + 1) * REGION)
	return math.sqrt(dx * dx + dz * dz)
end

local function version(server: any, key: number): number
	local chunk = server.physics.terrain.chunks[key]
	return if chunk then chunk.version else 0
end

local function foci(self: any, client: any): { any }
	local list = {}
	local focus = client.player.ReplicationFocus
	if focus and focus._i.inWorld then
		table.insert(list, { p = Physics.value(focus._i, "CFrame")._p, radius = self.streaming.target or 1024 })
	end
	for _, request in client.requests do
		table.insert(list, { p = request.p, radius = self.streaming.min or 128 })
	end
	return list
end

local function nextRegion(self: any, client: any, list: { any }): (number?, number)
	local best, bestScore = nil, math.huge
	for _, focus in list do
		local p, radius = focus.p, focus.radius
		for cx = (p.x - radius) // REGION, (p.x + radius) // REGION do
			for cz = (p.z - radius) // REGION, (p.z + radius) // REGION do
				local key = cx * 65536 + cz
				local score = distance(cx, cz, p)
				if score <= radius and score < bestScore and client.regions[key] ~= version(self.server, key) then
					best, bestScore = key, score
				end
			end
		end
	end
	return best, bestScore
end

-- Has everything within `radius` studs of a place arrived?
function Streaming.arrived(client: any, p: vector, radius: number): boolean
	for cx = (p.x - radius) // REGION, (p.x + radius) // REGION do
		for cz = (p.z - radius) // REGION, (p.z + radius) // REGION do
			if distance(cx, cz, p) <= radius and not client.regions[cx * 65536 + cz] then
				return false
			end
		end
	end
	return true
end

function Streaming.join(self: any, client: any)
	client.regions, client.requests, client.credit = {}, {}, 0
	client.peer.physics.terrain = Terrain.new()
end

function Streaming.step(self: any, client: any, dt: number)
	local list = foci(self, client)
	local chunks = client.peer.physics.terrain.chunks
	client.credit = math.min(client.credit + self.streaming.rate * dt, 1 + self.streaming.rate * dt)
	while client.credit >= 1 do
		local key = nextRegion(self, client, list)
		if not key then
			break
		end
		client.credit -= 1
		client.regions[key] = version(self.server, key)
		local source = self.server.physics.terrain.chunks[key]
		chunks[key] = if source
			then { heights = table.clone(source.heights), materials = table.clone(source.materials) }
			else nil
	end
	if self.clock.frame % 30 == 0 and #list > 0 then
		for key in client.regions do
			local cz = (key + 32768) % 65536 - 32768
			local cx = (key - cz) / 65536
			local near = false
			for _, focus in list do
				near = near or distance(cx, cz, focus.p) <= focus.radius * OUT
			end
			if not near then
				client.regions[key], chunks[key] = nil, nil
			end
		end
	end
	local peer = client.peer
	local focus = client.player.ReplicationFocus
	local own = focus and focus._i.id and peer.byId[focus._i.id]
	local paused = own ~= nil
		and own._i.inWorld
		and not Streaming.arrived(client, Physics.value(own._i, "CFrame")._p, 0)
	peer.paused = if paused then own._i else nil
	local props = peer.localPlayer._i.props
	if props.GameplayPaused ~= paused then
		props.GameplayPaused = paused
		Peer.notify(peer.localPlayer, "Changed:GameplayPaused")
	end
end

-- Player:RequestStreamAroundAsync, yields
function Streaming.request(self: any, client: any, p: vector, timeOut: number)
	local request = { p = p }
	table.insert(client.requests, request)
	local waited = 0
	while (timeOut <= 0 or waited < timeOut) and not Streaming.arrived(client, p, self.streaming.min or 128) do
		waited += self.server:pause(0.1)
	end
	table.remove(client.requests, table.find(client.requests, request))
end

return Streaming
