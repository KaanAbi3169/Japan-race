--!strict
-- Set-up of a car as one line of text, for an attribute of the car model: "part,part;setting=value".
local Tuning = require("./Tuning")

local SetupCodec = {}

local MAX_LENGTH = 4096

-- The order of the parts is kept, settings are sorted: equal set-ups give equal texts. "" = stock car.
function SetupCodec.encode(setup: Tuning.Setup): string
	local settings: { string } = {}
	for key, value in setup.settings or {} :: { [string]: number } do
		table.insert(settings, string.format("%s=%.17g", key, value))
	end
	table.sort(settings)
	local parts = table.concat(setup.parts, ",")
	return if #settings == 0 then parts else `{parts};{table.concat(settings, ",")}`
end

-- Only the form is checked here, the content by Tuning.apply.
function SetupCodec.decode(text: string): Tuning.Setup?
	if #text > MAX_LENGTH then
		return nil
	end
	local halves = string.split(text, ";")
	local settings: { [string]: number } = {}
	for _, item in if halves[2] then string.split(halves[2], ",") else {} do
		local key, value = string.match(item, "^([%w_]+)=(.+)$")
		local number = if value then tonumber(value) else nil
		if not key or not number then
			return nil
		end
		settings[key] = number
	end
	local parts = if halves[1] == "" then {} else string.split(halves[1], ",")
	return if #halves > 2 then nil else { parts = parts, settings = settings }
end

return table.freeze(SetupCodec)
