--!strict
-- Table "Measured" of POLICE_SYSTEM.md: luau -O2 --codegen tests/world_emergency_rates.luau -a [chases per line]
local Sim = require("./world_emergency_sim")

local count = tonumber((...)) or 24
local kinds: { Sim.Kind } = { "complies", "stubborn", "fast", "careless", "turner", "hider" }
local list = Sim.streets.list
for _, kind in kinds do
	for level = 1, 4 do
		local tally: { [string]: number }, seconds: { [string]: number } = {}, {}
		local blocks = 0
		for i = 1, count do
			local k = (i * 37 + level * 5) % #list + 1
			while list[k].length < 60 do
				k = k * 7 % #list + 1
			end
			local start = { way = list[k].index, along = 40 }
			local outcome, length, sim =
				Sim.chase({ kind = kind, level = level, start = start, seed = i * 10 + level }, 600)
			tally[outcome] = (tally[outcome] or 0) + 1
			seconds[outcome] = (seconds[outcome] or 0) + length
			blocks += sim.blocks
		end
		local line = `{kind} from level {level}:`
		for _, outcome in
			{ "complied", "stopped", "recorded", "escaped", "escaped_known", "abandoned", "released", "open" }
		do
			if tally[outcome] then
				line ..= string.format("  %s %d (%.0f s)", outcome, tally[outcome], seconds[outcome] / tally[outcome])
			end
		end
		print(`{line}  roadblocks {blocks}`)
	end
end
