--!strict
-- Commercial data, plausibility rules, JSON and generated files. No long simulations.
local Catalog = require("../src/vehicles/Catalog")
local Manufacturers = require("../src/vehicles/Manufacturers")
local Performance = require("../src/vehicles/Performance")
local PerformanceData = require("../src/vehicles/PerformanceData")
local SpecAnalysis = require("../src/vehicles/SpecAnalysis")
local SpecJson = require("../src/vehicles/SpecJson")
local T = require("./support/T")
local TireCompounds = require("../src/vehicles/TireCompounds")

local function clone(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local result: any = {}
	for key, child in value do
		result[key] = clone(child)
	end
	return result
end

local function codes(findings: { SpecAnalysis.Finding }): string
	local list = {}
	for _, finding in findings do
		table.insert(list, finding.code)
	end
	return table.concat(list, ",")
end

T.test("every catalog entry validates", function()
	T.equal(table.concat(Catalog.validate(), "\n"), "")
	T.truthy(#Catalog.list() >= 7)
end)

T.test("lookup works and unknown ids give nil", function()
	for _, entry in Catalog.list() do
		T.equal(Catalog.get(entry.id), entry)
		T.truthy(table.find(Catalog.byClass(entry.class), entry))
		T.truthy(table.find(Catalog.byMaker(entry.makerId), entry))
	end
	T.equal(Catalog.get("nope"), nil)
	T.equal(#Catalog.byClass("nope"), 0)
end)

T.test("changing the returned list does not change the catalog", function()
	local list = Catalog.list()
	local count = #list
	table.clear(list)
	T.equal(#Catalog.list(), count)
end)

T.test("eight complete makers with unique identity", function()
	local makers = Manufacturers.list()
	T.equal(#makers, 8)
	local seen: { [string]: boolean } = {}
	for _, maker in makers do
		for _, key in { maker.id, maker.name, maker.vinCode, maker.logo, maker.segment } do
			T.truthy(not seen[key], `"{key}" is used twice`)
			seen[key] = true
		end
		T.truthy(string.match(maker.vinCode, "^[A-HJ-NPR-Z0-9][A-HJ-NPR-Z0-9]$"), maker.vinCode)
		for _, text in { maker.philosophy, maker.history, maker.enginePhilosophy, maker.tuningCharacter, maker.logo } do
			T.truthy(#text > 20, `{maker.id} has an empty description`)
		end
		T.truthy(#maker.families >= 2 and #maker.signature >= 3, maker.id)
		T.truthy(maker.priceRange[1] < maker.priceRange[2], maker.id)
	end
end)

T.test("a family is 'available' exactly when a car of it exists", function()
	for _, maker in Manufacturers.list() do
		for _, family in maker.families do
			local found = false
			for _, entry in Catalog.byMaker(maker.id) do
				found = found or entry.family == family.name
			end
			T.equal(found, family.status == "available", `{maker.id} {family.name}`)
		end
	end
end)

T.test("engine figures match hand calculations", function()
	local spec = (Catalog.get("kobune_tomari") :: Catalog.Entry).spec
	local f = SpecAnalysis.figures(spec)
	-- 105.5 N*m at 6000 rpm = 66.3 kW = 90 PS
	T.near(f.peakPower / 1000, 105.5 * 6000 * 2 * math.pi / 60 / 1000, 0.3)
	-- front corner: 950 * 0.62 / 2 = 294.5 kg on 21200 N/m -> sqrt(k/m)/2pi = 1.350 Hz
	T.near(f.front.rideFrequency, 1.350, 0.002)
	-- mean damping 1750 / (2 * sqrt(21200 * 294.5)) = 0.350
	T.near(f.front.dampingRatio, 0.350, 0.002)
	local markgraf = (Catalog.get("kaltenrode_markgraf_v8") :: Catalog.Entry).spec
	-- 408 N*m * (1 + 0.8 * 1.2) at full boost
	T.near(SpecAnalysis.torqueAt(markgraf.engine, 4000), 408 * 1.96, 0.5)
end)

T.test("plausibility rules catch broken specs", function()
	local base = (Catalog.get("kobune_tomari") :: Catalog.Entry).spec
	local cases: { { any } } = {
		{
			"ride_frequency",
			function(s: any)
				s.frontSuspension.springRate *= 4
			end,
		},
		{
			"damping_ratio",
			function(s: any)
				s.rearSuspension.dampingBump, s.rearSuspension.dampingRebound = 200, 200
			end,
		},
		{
			"brakes_weak",
			function(s: any)
				s.brakes.maxTorqueFront = 500
			end,
		},
		{
			"brakes_rear_first",
			function(s: any)
				s.brakes.maxTorqueRear = 900
			end,
		},
		{
			"clutch_overload",
			function(s: any)
				s.gearbox.clutchCapacity = 100
			end,
		},
		{
			"cooling_deficit",
			function(s: any)
				s.engine.coolingCapacity = 300
			end,
		},
		{
			"inertia",
			function(s: any)
				s.inertia = vector.create(100, 1240, 100)
			end,
		},
		{
			"tire_load",
			function(s: any)
				s.frontTire.nominalLoad = 1000
			end,
		},
		{
			"engine_position",
			function(s: any)
				s.enginePosition = "mid"
			end,
		},
		{
			"shift_point",
			function(s: any)
				s.gearbox.upshiftRpm = 7000
			end,
		},
		{
			"invalid_spec",
			function(s: any)
				s.mass = 0 / 0
			end,
		},
	}
	for _, case in cases do
		local broken = clone(base)
		case[2](broken)
		T.truthy(string.find(codes(SpecAnalysis.check(broken).errors), case[1]), `{case[1]} was not detected`)
	end
	T.equal(codes(SpecAnalysis.check(base).errors), "")
end)

T.test("compounds: grip, wear and wet grip trade against each other", function()
	local c = TireCompounds.compounds
	local order = { "economy", "touring", "sport", "semi_slick", "slick" }
	for i = 2, #order do
		local a, b = c[order[i - 1]], c[order[i]]
		T.truthy(b.peakMuLat > a.peakMuLat and b.peakMuLong > a.peakMuLong, order[i])
		T.truthy(b.wearRate > a.wearRate and b.optimalTemperature > a.optimalTemperature, order[i])
	end
	T.truthy(
		c.slick.peakMuLat * c.slick.wetGrip < c.touring.peakMuLat * c.touring.wetGrip,
		"slicks must lose in the wet"
	)
	T.truthy(c.rain.peakMuLat * c.rain.wetGrip > c.sport.peakMuLat * c.sport.wetGrip, "rain tires must win in the wet")
	T.throws(function()
		TireCompounds.fit("chewing_gum", 0.3, 0.2)
	end, "unknown tire compound")
end)

T.test("performance index: better in any discipline means a higher index", function()
	local base: Performance.Result = {
		source = "simulated",
		to100 = 8,
		quarterMileSpeed = 48,
		topSpeed = 76,
		braking100 = 40,
		braking200 = 155,
		lateralG = 0.9,
		lateralLimitReached = true,
		rollAngle = 0.04,
	}
	T.equal(Performance.index(base), 500)
	for key, value in
		{ to100 = 7, quarterMileSpeed = 50, topSpeed = 80, braking100 = 37, braking200 = 140, lateralG = 1 } :: { [string]: number }
	do
		local better: any = table.clone(base)
		better[key] = value
		T.truthy(Performance.index(better) > 500, key)
	end
	local weak = table.clone(base)
	weak.lateralG, weak.lateralLimitReached, weak.tireGrip = 0.5, false, 0.9
	T.equal(Performance.index(weak), 500, "a grip figure limited by power must not lower the index")
	local slow = table.clone(base)
	slow.to100 = nil
	T.truthy(Performance.index(slow) < 300, "a car that never reaches 100 km/h")
	T.equal(Performance.rating(299), "E")
	T.equal(Performance.rating(300), "D")
	T.equal(Performance.rating(999), "X")
end)

T.test("generated figures belong to the current specs", function()
	for _, entry in Catalog.list() do
		local data = PerformanceData[entry.id]
		T.truthy(data, entry.id)
		T.equal(data.specFingerprint, SpecJson.fingerprint(entry.spec), `{entry.id}: run tools/export_vehicle_data.sh`)
		T.equal(data.result.source, "simulated")
	end
end)

T.test("JSON round trip of every spec is lossless", function()
	for _, entry in Catalog.list() do
		local text = SpecJson.encode(entry.spec)
		T.equal(SpecJson.encode(SpecJson.decode(text)), text, entry.id)
		T.equal(SpecJson.encode(SpecJson.decode(SpecJson.encode(entry.spec, "  "))), text, entry.id)
	end
end)

T.test("JSON handles escapes and rejects malformed input", function()
	local tricky = { a = 'q"\\\n\1é', b = { 1, -2.5, 1e-7 }, c = { d = true, e = false } }
	T.equal(SpecJson.decode(SpecJson.encode(tricky)).a, tricky.a)
	T.equal(SpecJson.decode('{"x":[1,2,{"y":"\\u00e9"}]}').x[3].y, "é")
	for _, bad in { "", "{", "[1,]", "{a:1}", '{"a" 1}', "nope", "1 2", '"open', "[1 2]", '"\\x"' } do
		T.throws(function()
			SpecJson.decode(bad)
		end, "invalid JSON", `accepted: {bad}`)
	end
	T.throws(function()
		SpecJson.decode(string.rep("[", 500))
	end, "nested")
	T.throws(function()
		SpecJson.encode({ 0 / 0 })
	end, "non%-finite")
	T.throws(function()
		-- selene: allow(mixed_table)
		SpecJson.encode({ 1, x = 2 })
	end, "string keys")
end)

T.test("fingerprint is FNV-1a and reacts to a tiny change", function()
	-- reference value of the algorithm for the 1-byte input "1": (offset ^ 0x31) * prime
	T.equal(SpecJson.fingerprint(1), "340ca71c")
	local spec = clone(Catalog.list()[1].spec)
	local before = SpecJson.fingerprint(spec)
	spec.mass += 0.5
	T.truthy(SpecJson.fingerprint(spec) ~= before)
end)

T.finish()
