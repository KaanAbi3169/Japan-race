--!strict
--!native
-- Day, weather and water film: determinism, continuity, shares over a long time, drying, shown = simulated, grip.
local FirstDistrict = require("../src/world/roads/FirstDistrict")
local Look = require("../src/client/weather/Look")
local ProvingGround = require("../src/vehicles/ProvingGround")
local RoadNetwork = require("../src/world/roads/RoadNetwork")
local RoadSurface = require("../src/world/roads/RoadSurface")
local Surfaces = require("../src/physics/Surfaces")
local T = require("./support/T")
local Tire = require("../src/physics/Tire")
local Vehicle = require("../src/physics/Vehicle")
local Weather = require("../src/world/Weather")
local spec = require("../src/vehicles/catalog/tsurugane_setsuna_rs")

local NOW = 1790000000 -- a Unix time, as GetServerTimeNow returns it
local FIELDS = {
	"hour",
	"sunElevation",
	"daylight",
	"cloudCover",
	"fog",
	"rain",
	"waterDepth",
	"airTemperature",
	"roadTemperature",
	"wind",
	"streetLamps",
	"carLamps",
	"kind",
	"rainIn",
	"rainEnds",
}

local function same(a: any, b: any, note: string)
	for _, field in FIELDS do
		T.equal(a[field], b[field], `{note}: {field}`)
	end
end

type Shower = { peak: number, first: number, last: number, dry: number, top: number }
-- Every rain of a period: first and last second with rain, first dry second after it, deepest film.
local function rains(model: Weather.Model, from: number, to: number): { Shower }
	local list: { Shower } = {}
	local open: Shower? = nil
	for time = from, to do
		local state = Weather.at(model, time)
		if state.rain > 0 and not open then
			open = { peak = 0, first = time, last = time, dry = 0, top = 0 }
		end
		if open then
			open.top = math.max(open.top, state.waterDepth)
			open.peak = math.max(open.peak, state.rain)
			if state.rain > 0 then
				open.last = time
			elseif state.waterDepth == 0 then
				open.dry = time
				table.insert(list, open)
				open = nil
			end
		end
	end
	return list
end

T.test("two players with the seed see the same, whenever they join and in whatever order they ask", function()
	local early, late = Weather.new(77), Weather.new(77)
	for i = 0, 6 * 3600, 7 do
		Weather.at(early, NOW + i) -- has played for hours
	end
	for i = 0, 300 do
		local time = NOW + (i * 7919) % 86400 + i / 7
		same(Weather.at(late, time), Weather.at(early, time), `at {time}`)
	end
	-- Frame rate: asking 60 times a second does not change what somebody sees who asks once.
	local start = NOW + 5000
	for i = 0, 1200 * 60, 13 do
		Weather.at(early, start + i / 60)
	end
	same(Weather.at(early, start + 1200), Weather.at(Weather.new(77), start + 1200), "after 60 Hz")
end)

T.test("another seed is another sky", function()
	local a, b = Weather.new(1), Weather.new(2)
	local different = 0
	for i = 1, 100 do
		if math.abs(Weather.at(a, NOW + i * 600).cloudCover - Weather.at(b, NOW + i * 600).cloudCover) > 0.05 then
			different += 1
		end
	end
	T.truthy(different > 50, `only {different} of 100`)
end)

T.test("nothing jumps: ten hours in quarter seconds, borders of slots included", function()
	-- Largest change per second that a player may meet, from the durations in docs/world-design/weather.md
	local limits: { [string]: number } = {
		cloudCover = 1.5 / 240, -- slope of smoothstep over 240 s
		fog = 1.5 / 240,
		daylight = 0.03,
		rain = 35 * 1.5 / 100 + 1,
		waterDepth = 0.04,
		airTemperature = 0.06,
		roadTemperature = 0.35,
		sunElevation = math.rad(0.3),
	}
	local dt = 0.25
	for _, seed in { 3, 4 } do
		local model = Weather.new(seed)
		local before: any = Weather.at(model, NOW)
		for i = 1, 5 * 3600 / dt do
			local state: any = Weather.at(model, NOW + i * dt)
			for field, limit in limits do
				local change = math.abs(state[field] - before[field])
				if not (change <= limit * dt) then
					error(`{field} jumps by {change} at {state.time} (seed {seed})`)
				end
			end
			local hours = (state.hour - before.hour) % 24
			T.between(hours, 0, 1.01 / 60 * dt, "clock")
			T.truthy(vector.magnitude(state.wind - before.wind) < 1.2 * dt, "wind")
			before = state
		end
	end
end)

T.test("values stay in the range that road and physics expect", function()
	for seed = 1, 20 do
		local model = Weather.new(seed)
		for i = 0, 2880 do
			local s = Weather.at(model, NOW + i * 60)
			T.between(s.hour, 0, 24)
			T.between(s.cloudCover, 0, 1)
			T.between(s.fog, 0, 1)
			T.between(s.rain, 0, 35)
			T.between(s.waterDepth, 0, 1.4) -- below the 1.5 mm of the wet test strip
			T.between(s.airTemperature, 3, 28, "no ice, no heat")
			T.between(s.roadTemperature, 3, 55)
			T.between(vector.magnitude(s.wind), 0, 11)
		end
	end
end)

T.test("a day takes 36 minutes and the sun is up from 6 to 18 o'clock", function()
	local model = Weather.new(9)
	for i = 0, 5000 do
		local s = Weather.at(model, NOW + i * 5)
		T.near((Weather.at(model, NOW + i * 5 + 2160).hour - s.hour + 12) % 24 - 12, 0, 1e-6)
		if math.abs(s.hour - 6) > 0.01 and math.abs(s.hour - 18) > 0.01 then
			T.equal(s.sunElevation > 0, s.hour > 6 and s.hour < 18, `sun at {s.hour}`)
		end
	end
end)

T.test("night is frequent, rain is regular and not dominant", function()
	local count, night, raining, wet, lamps, sessions, metRain, metDark = 0, 0, 0, 0, 0, 0, 0, 0
	for seed = 1, 30 do
		local model = Weather.new(seed * 1000 + 7)
		local rainy: { boolean }, dark: { boolean } = {}, {}
		for i = 1, 5760 do -- one real day in steps of 15 s
			local s = Weather.at(model, NOW + i * 15)
			count += 1
			night += if s.sunElevation < 0 then 1 else 0
			raining += if s.rain > 0 then 1 else 0
			wet += if s.waterDepth > 0.02 then 1 else 0
			lamps += if s.streetLamps then 1 else 0
			rainy[i], dark[i] = s.waterDepth > 0.02, s.daylight < 0.1
		end
		for from = 1, 5760 - 120, 20 do -- a visit of 30 minutes
			sessions += 1
			local r, d = false, false
			for i = from, from + 119 do
				r, d = r or rainy[i], d or dark[i]
			end
			metRain += if r then 1 else 0
			metDark += if d then 1 else 0
		end
	end
	T.near(night / count, 21 / 36, 0.01, "2.5 + 16 + 2.5 of 36 minutes")
	T.between(raining / count, 0.08, 0.18, "rain")
	T.between(wet / count, 0.12, 0.25, "wet road")
	T.between(lamps / count, 0.58, 0.72, "street lamps")
	T.between(metRain / sessions, 0.5, 0.8, "a visit of 30 minutes with a wet road")
	T.truthy(metDark / sessions > 0.99, "a visit of 30 minutes without night")
	print(
		string.format(
			"        rain %.1f %%, wet %.1f %%, sun down %.1f %%, wet road in %.0f %% of 30 min visits",
			raining / count * 100,
			wet / count * 100,
			night / count * 100,
			metRain / sessions * 100
		)
	)
end)

T.test("rain is announced: clouds first, and the forecast is right to the second", function()
	for seed = 1, 6 do
		local model = Weather.new(seed)
		for _, rain in rains(model, NOW, NOW + 20000) do
			if rain.first < NOW + 300 then
				continue
			end
			T.near(Weather.at(model, rain.first - 200).rainIn, 200, 1.01)
			T.equal(Weather.at(model, rain.first + 30).rainIn, 0)
			local ends = Weather.at(model, rain.first + 30).rainEnds
			T.near(rain.first + 30 + ends, rain.last, 1.01)
			T.truthy(Weather.at(model, rain.first).cloudCover > 0.8, "rain from an open sky")
			local ramp = Weather.at(model, rain.first + 20).rain
			T.truthy(ramp < 0.2 * rain.peak, "starts within seconds")
		end
	end
end)

T.test("the driver hears of every rain 4 and 1 minutes before and 1 minute before its end", function()
	local model = Weather.new(11)
	local before = Weather.at(model, 0)
	local heard: { [string]: number }, rains, ends = {}, 0, 0
	local last = ""
	for i = 1, 6 * 3600 * 4 do
		local now = Weather.at(model, i / 4)
		local notice = Weather.notice(before, now)
		if notice then
			T.truthy(notice ~= last, `{notice} twice`)
			last = notice
			heard[notice] = (heard[notice] or 0) + 1
			if notice == "rain_near" then
				T.near(now.rainIn, 60, 0.5)
			elseif notice == "rain_soon" then
				T.near(now.rainIn, 240, 0.5)
			else
				T.near(now.rainEnds, 60, 0.5)
			end
		end
		if before.rainIn > 0 and now.rainIn == 0 then
			rains += 1
		elseif before.rainEnds > 0 and now.rainEnds == 0 then
			ends += 1
		end
		before = now
	end
	T.truthy(rains > 5, `{rains}`)
	for name, count in heard do
		T.near(count, if name == "rain_ending" then ends else rains, 1, name)
	end
	T.truthy(heard.rain_soon and heard.rain_near and heard.rain_ending)
end)

T.test("the road gets wet minutes after the rain begins and dries with time, sun and wind", function()
	local day, night, storms = {}, {}, 0
	for seed = 1, 40 do
		local model = Weather.new(seed)
		for _, rain in rains(model, NOW, NOW + 43200) do
			T.truthy(rain.dry - rain.last > 20, "dry at once")
			T.truthy(rain.dry - rain.last < 330, "the next slot would begin wet")
			-- Never deeper than the equilibrium of the Gallaway formula for the strongest minute
			T.truthy(rain.top <= 0.15 * rain.peak ^ 0.59 + 1e-6, "more water than the drainage allows")
			if rain.peak > 15 then
				storms += 1
				T.truthy(rain.top > 0.5, "heavy rain closes the film")
				T.truthy(Weather.at(model, rain.first + 30).waterDepth < 0.1, "wet at once")
				-- Only from equal starting depth on is the time comparable
				local time = rain.last
				while Weather.at(model, time).waterDepth > 0.15 do
					time += 1
				end
				local state = Weather.at(model, time)
				local list = if state.sunElevation > math.rad(25)
					then day
					elseif state.sunElevation < math.rad(-10) then night
					else nil
				if list then
					table.insert(list, rain.dry - time)
				end
			end
		end
	end
	T.truthy(storms > 100 and #day > 10 and #night > 10, "too few cases to judge")
	local function mean(list: { number }): number
		local sum = 0
		for _, value in list do
			sum += value
		end
		return sum / #list
	end
	T.truthy(mean(day) < 0.85 * mean(night), `day {mean(day)} s, night {mean(night)} s`)
end)

T.test("a wet road is always dry before the slot ends, even in the coldest calm night", function()
	-- Own integration of the worst case: strongest and longest rain, no evaporation, only spray and drainage.
	local depth = 0.15 * 35 ^ 0.59
	local seconds = 0
	while depth > 0 do
		depth -= 0.1 * (3 * (depth / 0.15) ^ (1 / 0.59) / 3600 + 0.0006)
		seconds += 0.1
	end
	T.truthy(330 + 480 + seconds < Weather.SLOT, `needs {seconds} s`)
	for seed = 1, 100 do
		local model = Weather.new(seed)
		for slot = 1, 70 do
			local border = (NOW // Weather.SLOT + slot) * Weather.SLOT
			T.equal(Weather.at(model, border - 0.001).waterDepth, 0, `seed {seed}`)
			T.equal(Weather.at(model, border).waterDepth, 0)
		end
	end
end)

T.test("lamps switch at dusk and dawn, not on and off", function()
	for seed = 1, 20 do
		local model = Weather.new(seed)
		local street, car = -math.huge, -math.huge
		local before = Weather.at(model, NOW)
		for i = 1, 14400 do
			local s = Weather.at(model, NOW + i)
			if s.streetLamps ~= before.streetLamps then
				T.truthy(i - street > 120, `street lamps after {i - street} s`)
				street = i
			end
			if s.carLamps ~= before.carLamps then
				T.truthy(i - car > 45, `car lamps after {i - car} s`)
				car = i
			end
			if s.sunElevation < 0 then
				T.truthy(s.streetLamps and s.carLamps, "dark street")
			end
			T.truthy(s.carLamps or s.rain < 1, "no lamps in the rain")
			before = s
		end
	end
end)

T.test("the shown water is the simulated water", function()
	local wet = 0
	local env = Vehicle.defaultEnvironment()
	local model = Weather.new(12)
	for i = 0, 7200 do
		local state = Weather.at(model, NOW + i)
		for _, exposure in { 1, 0.4, 0 } do
			Weather.apply(state, exposure, 0, env)
			local level = Look.filmLevel(state.waterDepth * exposure)
			T.near(level * Look.FILM_STEP, env.waterDepth, Look.FILM_STEP, "film")
			T.equal(level > 0, env.waterDepth > 0, "wet for the tires, dry for the eye")
			wet += if level > 0 then 1 else 0
		end
	end
	T.truthy(wet > 200, "no rain in this test")
	-- Every step looks different: darker and shinier. Dry = as built.
	local dark, shine = Look.road(0)
	T.equal(dark, 1)
	T.equal(shine, 0)
	for level = 1, Look.filmLevel(1.4) do
		local d, r = Look.road(level)
		T.truthy(d < dark and r > shine, `level {level} looks like {level - 1}`)
		T.truthy(dark - d < 0.1 and r - shine < 0.05, "visible step")
		dark, shine = d, r
	end
	T.near(shine, 0.25, 0.05, "the wet strip of the proving ground")
end)

T.test("the sky has no steps and is never black", function()
	local model = Weather.new(21)
	local before: any = Look.sky(Weather.at(model, NOW))
	for i = 1, 4 * 7200 do -- quarter seconds
		local look: any = Look.sky(Weather.at(model, NOW + i / 4))
		for name, value in look do
			local old = before[name]
			if type(value) == "table" then
				for c = 1, 3 do
					T.near(value[c], old[c], 0.01, name)
					T.between(value[c], 0, 1, name)
				end
			elseif name ~= "clockTime" then
				T.near(value, old, 0.02, name)
			end
		end
		T.truthy(look.outdoorAmbient[3] >= 0.2 and look.outdoorAmbient[3] > look.outdoorAmbient[1], "blue shadows")
		T.truthy(look.outdoorAmbient[1] >= look.ambient[1], "the engine would clamp it")
		before = look
	end
	T.equal(Look.drops(0), 0)
	T.truthy(Look.drops(2) > 0.1 and Look.drops(35) <= 1)
end)

T.test("a gallery is dry inside, with a transition behind the portal; tagged water stays", function()
	local net = RoadNetwork.build(FirstDistrict)
	local shelter = Weather.shelter(net)
	T.equal(#shelter, 1)
	local found = false
	for _, road in net.roads do
		for _, structure in road.structures do
			if structure.kind ~= "tunnel" then
				continue
			end
			found = true
			local last = 1
			for s = structure.from - 10, structure.to + 10, 0.25 do
				local p = RoadSurface.at(road.surface, s, 1) + vector.create(0, 0.5, 0)
				local share = Weather.exposure(shelter, p)
				T.truthy(math.abs(share - last) < 0.06, "jump at the portal")
				if s < structure.from or s > structure.to then
					T.equal(share, 1)
				elseif s > structure.from + 8.5 and s < structure.to - 8.5 then
					T.equal(share, 0)
				end
				last = share
			end
			local middle = RoadSurface.at(road.surface, (structure.from + structure.to) / 2, 0)
			T.equal(Weather.exposure(shelter, middle + vector.create(0, 12, 0)), 1, "on the roof")
		end
	end
	T.truthy(found)
	T.equal(#Weather.shelter(nil), 0)
	T.equal(Weather.exposure({}, vector.zero), 1)

	local env = Vehicle.defaultEnvironment()
	local model = Weather.new(12)
	local time = NOW
	while Weather.at(model, time).waterDepth < 0.3 do
		time += 10
	end
	local state = Weather.at(model, time)
	Weather.apply(state, 0, 0, env)
	T.equal(env.waterDepth, 0)
	T.equal(vector.magnitude(env.wind), 0)
	Weather.apply(state, 0, 1.5, env)
	T.equal(env.waterDepth, 1.5)
	Weather.apply(state, 1, 0, env)
	T.equal(env.waterDepth, state.waterDepth)
	T.equal(env.trackTemperature, state.roadTemperature)
end)

T.test("grip through the real tire model: falls with the film, aquaplanes in heavy rain, comes back", function()
	local tire = spec.frontTire
	local env = Vehicle.defaultEnvironment()
	local function grip(state: Weather.State, speed: number): number
		Weather.apply(state, 1, 0, env)
		local warm = Tire.newState(tire.optimalTemperature)
		return Tire.gripFactor(tire, warm, Surfaces.asphalt, tire.nominalLoad, 1, env.waterDepth, speed)
	end
	local model = Weather.new(5)
	local storm: Shower? = nil
	for _, rain in rains(model, NOW, NOW + 86400) do
		if rain.top > (if storm then storm.top else 0) then
			storm = rain
		end
	end
	assert(storm, "no rain in a day")
	T.truthy(storm.top > 0.8)
	local top = storm.first
	while Weather.at(model, top).waterDepth < storm.top do
		top += 1
	end
	local before = grip(Weather.at(model, storm.first - 60), 15)
	T.near(before, 1, 1e-6, "dry asphalt at the optimum")
	T.near(grip(Weather.at(model, top), 15) / before, tire.wetGrip, 1e-6, "slow: the wet grip of the compound")
	T.truthy(grip(Weather.at(model, top), 60) < 0.9 * grip(Weather.at(model, top), 15), "fast: aquaplaning")
	T.near(grip(Weather.at(model, storm.dry), 15), before, 1e-6, "dry again")
	local last = before
	for time = storm.first, storm.dry do
		local now = grip(Weather.at(model, time), 30)
		T.truthy(math.abs(now - last) < 0.03, `grip jumps from {last} to {now}`)
		last = now
	end

	-- The whole car needs a longer way to stop.
	local function braking(state: Weather.State): number
		return ProvingGround.braking(spec, 27.78, { waterDepth = state.waterDepth }).distance
	end
	local dry, wet = braking(Weather.at(model, storm.first - 60)), braking(Weather.at(model, top))
	T.between(wet / dry, 1.15, 1.8, `braking {dry} m dry, {wet} m wet`)
	print(string.format("        100 km/h to 0: %.1f m dry, %.1f m with %.2f mm of water", dry, wet, storm.top))
end)

T.finish()
