--!strict
--[[
	The profiles of the players on this server: joins ProfileSessions to Players and the data store.
	Always ask for the profile again; it is replaced when the data store answers late (`replaced`).
]]
local GarageDesk = require("@game/ReplicatedStorage/Redline/profile/GarageDesk")
local HttpService = game:GetService("HttpService")
local Profile = require("@game/ReplicatedStorage/Redline/profile/Profile")
local ProfileBackend = require("./ProfileBackend")
local ProfileSessions = require("@game/ReplicatedStorage/Redline/profile/ProfileSessions")
local ProfileStore = require("@game/ReplicatedStorage/Redline/profile/ProfileStore")

local PlayerData = {}
PlayerData.__index = PlayerData

export type Host = {
	replaced: (player: Player) -> (), -- the stored profile arrived and took the place of the temporary one
	lost: (player: Player) -> (), -- another server owns the profile; the player has to leave
	report: (message: string) -> (),
}
type Fields = { _sessions: ProfileSessions.ProfileSessions, _visits: { [Player]: ProfileSessions.Visit } }
export type PlayerData = typeof(setmetatable({} :: Fields, PlayerData))

local function newProfile(): Profile.Profile
	return GarageDesk.newProfile(os.time())
end

function PlayerData.serial(): number
	return math.random(1, 999999)
end

-- The first car of a new player
local function welcome(visit: ProfileSessions.Visit)
	local profile = visit.profile
	if profile then
		GarageDesk.welcome(profile, PlayerData.serial(), os.time())
	end
end

function PlayerData.new(host: Host): PlayerData
	local visits: { [Player]: ProfileSessions.Visit } = {}
	local function owner(visit: ProfileSessions.Visit): Player?
		for player, other in visits do
			if other == visit then
				return player
			end
		end
		return nil
	end
	local sessions = ProfileSessions.new({
		store = ProfileStore.new(ProfileBackend.new(), function()
			return os.time()
		end, newProfile),
		create = newProfile,
		newSession = function()
			return HttpService:GenerateGUID(false)
		end,
		now = os.clock,
		wait = function(seconds: number)
			task.wait(seconds)
		end,
		spawn = function(callback: () -> ())
			task.spawn(callback)
		end,
		report = function(key: string, message: string)
			host.report(`{key}: {message}`)
		end,
		onLoaded = function(visit)
			welcome(visit)
			local player = owner(visit)
			if player then
				host.replaced(player)
			end
		end,
		onLost = function(visit)
			local player = owner(visit)
			if player then
				host.lost(player)
			end
		end,
	})
	return setmetatable({ _sessions = sessions, _visits = visits } :: Fields, PlayerData)
end

-- Yields. Returns false when the player left meanwhile or the server is closing.
function PlayerData.open(self: PlayerData, player: Player): boolean
	local visit = self._sessions:open(ProfileBackend.key(player.UserId))
	self._visits[player] = visit
	self._sessions:load(visit)
	if self._visits[player] ~= visit or not visit.profile then
		return false
	end
	welcome(visit)
	task.spawn(function()
		self._sessions:run(visit)
	end)
	return true
end

-- Yields until the final save is confirmed or its time is up. The profile must not change any more.
function PlayerData.close(self: PlayerData, player: Player)
	local visit = self._visits[player]
	self._visits[player] = nil
	if visit then
		self._sessions:close(visit)
	end
end

function PlayerData.closeAll(self: PlayerData)
	self._sessions:closeAll()
end

function PlayerData.profile(self: PlayerData, player: Player): Profile.Profile?
	local visit = self._visits[player]
	return if visit and (visit.status == "active" or visit.status == "temporary") then visit.profile else nil
end

-- Nothing is stored while this is true.
function PlayerData.isTemporary(self: PlayerData, player: Player): boolean
	local visit = self._visits[player]
	return visit == nil or visit.status ~= "active"
end

return table.freeze(PlayerData)
