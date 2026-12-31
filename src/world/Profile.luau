--!strict
--[[
	Vertical road profile over distance: height and grade are both continuous.
	Hills are lists of { distance, grade } knots with linear grade in between (parabolic vertical
	curves as used in road design); rough roads are smoothly windowed sine waves.
]]
local Profile = {}

export type Wave = { from: number, to: number, amplitude: number, wavelength: number, fade: number }

export type Profile = {
	length: number,
	knots: { { number } }, -- { distance, grade }
	heights: { number }, -- height at each knot
	waves: { Wave },
}

function Profile.new(length: number, knots: { { number } }?, waves: { Wave }?): Profile
	local list = knots or { { 0, 0 }, { length, 0 } }
	assert(list[1][1] == 0 and list[#list][1] == length, "knots must span the whole profile")
	local heights = { 0 }
	for i = 2, #list do
		local a, b = list[i - 1], list[i]
		assert(b[1] > a[1], "knots must ascend")
		heights[i] = heights[i - 1] + (a[2] + b[2]) / 2 * (b[1] - a[1])
	end
	return { length = length, knots = list, heights = heights, waves = waves or {} }
end

-- Up-plateau-down hill whose straight part has exactly `grade` and which tops out at `height`.
function Profile.hill(length: number, approach: number, grade: number, height: number, curve: number): Profile
	local straight = height / grade - curve -- both vertical curves together climb grade * curve
	assert(straight > 0, "hill too low for its vertical curves")
	local a = approach
	local rise = curve + straight + curve
	local plateau = length - 2 * (approach + rise)
	assert(plateau > 0, "hill does not fit")
	local b = a + rise + plateau
	return Profile.new(length, {
		{ 0, 0 },
		{ a, 0 },
		{ a + curve, grade },
		{ a + curve + straight, grade },
		{ a + rise, 0 },
		{ b, 0 },
		{ b + curve, -grade },
		{ b + curve + straight, -grade },
		{ b + rise, 0 },
		{ length, 0 },
	})
end

local function window(wave: Wave, d: number): (number, number)
	if d <= wave.from or d >= wave.to then
		return 0, 0
	end
	local x = math.min(d - wave.from, wave.to - d) / wave.fade
	if x >= 1 then
		return 1, 0
	end
	local sign = if d - wave.from < wave.to - d then 1 else -1
	return x * x * (3 - 2 * x), sign * 6 * x * (1 - x) / wave.fade
end

-- height (m), grade (dh/dd)
function Profile.at(profile: Profile, distance: number): (number, number)
	local d = math.clamp(distance, 0, profile.length)
	local knots = profile.knots
	local i = 2
	while i < #knots and knots[i][1] < d do
		i += 1
	end
	local a, b = knots[i - 1], knots[i]
	local span, x = b[1] - a[1], d - a[1]
	local slope = (b[2] - a[2]) / span
	local grade = a[2] + slope * x
	local height = profile.heights[i - 1] + a[2] * x + 0.5 * slope * x * x
	for _, wave in profile.waves do
		local w, dw = window(wave, d)
		if w > 0 then
			local k = 2 * math.pi / wave.wavelength
			local phase = k * (d - wave.from)
			-- 1 - cos: only bumps, never below the base road
			local shape = 0.5 * wave.amplitude * (1 - math.cos(phase))
			height += w * shape
			grade += dw * shape + w * 0.5 * wave.amplitude * k * math.sin(phase)
		end
	end
	return height, grade
end

return table.freeze(Profile)
