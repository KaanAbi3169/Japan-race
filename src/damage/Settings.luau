--!strict
--[[
	Damage modes. A session (race, free-roam server) picks ONE preset and the server passes it to
	every call for every car, so nobody drives with different rules. Presets are frozen and there
	is deliberately no per-player argument anywhere in this package.
]]
export type Mode = "off" | "visual" | "reduced" | "full"
export type Settings = {
	mode: Mode,
	visual: boolean, -- body, glass, lights, dents
	mechanical: number, -- multiplier on component and wheel damage
	healthFloor: number, -- damage never takes component health below this
	wheelDetachment: boolean,
	progressive: boolean, -- leaks, overheating, wear
}

local presets: { [string]: Settings } = {
	off = {
		mode = "off",
		visual = false,
		mechanical = 0,
		healthFloor = 1,
		wheelDetachment = false,
		progressive = false,
	},
	visual = {
		mode = "visual",
		visual = true,
		mechanical = 0,
		healthFloor = 1,
		wheelDetachment = false,
		progressive = false,
	},
	reduced = {
		mode = "reduced",
		visual = true,
		mechanical = 0.5,
		healthFloor = 0.35,
		wheelDetachment = false,
		progressive = true,
	},
	full = {
		mode = "full",
		visual = true,
		mechanical = 1,
		healthFloor = 0,
		wheelDetachment = true,
		progressive = true,
	},
}
for _, preset in presets do
	table.freeze(preset)
end

local Settings = {}

function Settings.get(mode: Mode): Settings
	local preset = presets[mode]
	if not preset then
		error(`unknown damage mode "{mode}"`, 2)
	end
	return preset
end

Settings.DEFAULT = presets.full

return table.freeze(Settings)
