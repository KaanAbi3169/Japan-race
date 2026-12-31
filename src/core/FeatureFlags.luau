--!strict
-- Boolean feature flags. Precedence: kill-switch, then override, then default.
local FeatureFlags = {}
FeatureFlags.__index = FeatureFlags

type Fields = {
	_defaults: { [string]: boolean },
	_overrides: { [string]: boolean },
	_killed: { [string]: string }, -- flag -> reason
}
export type FeatureFlags = typeof(setmetatable({} :: Fields, FeatureFlags))

function FeatureFlags.new(defaults: { [string]: boolean }): FeatureFlags
	return setmetatable({ _defaults = table.clone(defaults), _overrides = {}, _killed = {} } :: Fields, FeatureFlags)
end

local function known(self: FeatureFlags, flag: string)
	if self._defaults[flag] == nil then
		error(`unknown feature flag "{flag}"`, 3)
	end
end

function FeatureFlags.isEnabled(self: FeatureFlags, flag: string): boolean
	known(self, flag)
	if self._killed[flag] then
		return false
	end
	local override = self._overrides[flag]
	if override ~= nil then
		return override
	end
	return self._defaults[flag]
end

-- nil removes the override.
function FeatureFlags.override(self: FeatureFlags, flag: string, enabled: boolean?)
	known(self, flag)
	self._overrides[flag] = enabled :: any
end

-- Forces the flag off, whatever overrides say now or later, until revive() is called.
function FeatureFlags.kill(self: FeatureFlags, flag: string, reason: string?)
	known(self, flag)
	self._killed[flag] = reason or "no reason given"
end

function FeatureFlags.revive(self: FeatureFlags, flag: string)
	known(self, flag)
	self._killed[flag] = nil
end

function FeatureFlags.killReason(self: FeatureFlags, flag: string): string?
	known(self, flag)
	return self._killed[flag]
end

return FeatureFlags
