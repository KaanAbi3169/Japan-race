--!strict
-- Prints the freshly simulated comparison table of all catalog cars (Markdown).
local Catalog = require("../src/vehicles/Catalog")
local Performance = require("../src/vehicles/Performance")
local SpecAnalysis = require("../src/vehicles/SpecAnalysis")

local function cell(format: string, value: number?): string
	return if value then string.format(format, value) else "-"
end

print("| Car | Class | PS | kg | 0-100 s | 0-200 s | 1/4 mile s | Top km/h | 100-0 m | Lateral g | PI |")
print("|---|---|---|---|---|---|---|---|---|---|---|")
local start = os.clock()
local count = 0
for _, entry in Catalog.list() do
	local r = Performance.measure(entry.spec)
	local index = Performance.index(r)
	count += 1
	print("| " .. table.concat({
		entry.displayName,
		entry.class,
		cell("%.0f", SpecAnalysis.figures(entry.spec).peakPower / 735.5),
		cell("%.0f", entry.spec.mass),
		cell("%.2f", r.to100),
		cell("%.2f", r.to200),
		cell("%.2f", r.quarterMile),
		cell("%.0f", r.topSpeed * 3.6),
		cell("%.1f", r.braking100),
		(if r.lateralLimitReached then "" else ">= ") .. cell("%.2f", r.lateralG),
		`{index} {Performance.rating(index)}`,
	}, " | ") .. " |")
end
print(string.format("%.2f s CPU per car", (os.clock() - start) / count))
