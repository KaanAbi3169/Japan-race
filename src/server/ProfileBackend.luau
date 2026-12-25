--!strict
--[[
	Data store access for ProfileStore. In an unpublished place, or in Studio without API access, there is no data
	store: every request then fails and players get a temporary profile.
]]
local DataStoreService = game:GetService("DataStoreService")
local ProfileStore = require("@game/ReplicatedStorage/Redline/profile/ProfileStore")

local ProfileBackend = {}

ProfileBackend.STORE = "PlayerProfiles"

function ProfileBackend.key(userId: number): string
	return `user_{userId}`
end

function ProfileBackend.new(): ProfileStore.Backend
	local store: DataStore? = nil
	return {
		update = function(key: string, transform: (old: any) -> any): (boolean, string?)
			local ok, message = pcall(function()
				local open = store or DataStoreService:GetDataStore(ProfileBackend.STORE)
				store = open
				open:UpdateAsync(key, function(old: any, info: DataStoreKeyInfo?)
					local new = transform(old)
					if new == nil then
						return nil :: any
					end
					-- Keep the user id attached: Roblox uses it for data deletion requests.
					if info then
						return new, info:GetUserIds()
					end
					local userId = tonumber(string.match(key, "-?%d+$")) :: number
					return new, if userId > 0 then { userId } else {} -- Studio test players have negative ids
				end)
			end)
			return ok, if ok then nil else tostring(message)
		end,
	}
end

return table.freeze(ProfileBackend)
