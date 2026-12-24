--!strict
--[[
	Physics GroundQuery backed by workspace:Raycast. Parts tagged with a smooth surface id are
	refined to the exact analytic surface, so wheels never feel the edges of the built facets.
]]
local Convert = require("./Convert")
local Layout = require("../world/ProvingGroundLayout")
local PhysicsTypes = require("../physics/Types")
local SurfaceTags = require("./SurfaceTags")
local Units = require("../shared/Units")

local GroundQuery = {}

export type Query = {
	cast: PhysicsTypes.GroundQuery,
	-- Mean standing water below the wheels since the last call (mm); resets the average.
	takeWater: () -> number,
}

function GroundQuery.new(exclude: { Instance }, layout: Layout.Layout?): Query
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = true
	params.RespectCanCollide = true

	local cache: { [BasePart]: SurfaceTags.Info } = setmetatable({}, { __mode = "k" }) :: any
	local lastId: string? = nil
	local lastHint = 0
	local waterSum, waterCount = 0, 0

	local function cast(origin: vector, direction: vector, maxDistance: number): PhysicsTypes.GroundHit?
		local result = workspace:Raycast(
			Convert.studs(origin),
			Convert.toVector3(direction * (maxDistance * Units.STUDS_PER_METER)),
			params
		)
		local info: SurfaceTags.Info? = nil
		if result then
			local part = result.Instance
			info = cache[part]
			if not info then
				if part:IsA("Terrain") then
					-- Terrain has one material per hit, so it must not be cached.
					info = {
						surface = SurfaceTags.fromMaterial(result.Material),
						water = 0,
						smoothId = nil :: string?,
						smoothHint = 0,
						moving = false,
					}
				else
					info = SurfaceTags.read(part)
					cache[part] = info :: SurfaceTags.Info
				end
			end
		end

		if result and info then
			waterSum += info.water
			waterCount += 1
			local distance = result.Distance * Units.METERS_PER_STUD
			local smoothId = info.smoothId
			if smoothId and layout then
				lastId = smoothId
				local d, n, hint = Layout.refine(layout, smoothId, info.smoothHint, origin, direction, distance)
				lastHint = hint
				-- 0.15 m: larger differences mean the tag does not describe this place.
				if d and n and math.abs(d - distance) < 0.15 and d >= 0 then
					return { distance = d, normal = n, surface = info.surface, velocity = vector.zero }
				end
			elseif lastId and layout then
				-- Hairline gap between two facets: the ray went through to the ground below.
				local d, n = Layout.refine(layout, lastId, lastHint, origin, direction, distance)
				if d and n and d >= 0 and d < distance - 0.02 then
					return { distance = d, normal = n, surface = "asphalt", velocity = vector.zero }
				end
				if not d then
					lastId = nil
				end
			end
			return {
				distance = distance,
				normal = Convert.toVector(result.Normal),
				surface = info.surface,
				velocity = if info.moving
					then Convert.meters((result.Instance :: BasePart):GetVelocityAtPosition(result.Position))
					else vector.zero,
			}
		end
		if lastId and layout then
			local d, n = Layout.refine(layout, lastId, lastHint, origin, direction, maxDistance * 0.7)
			if d and n and d >= 0 and d <= maxDistance then
				return { distance = d, normal = n, surface = "asphalt", velocity = vector.zero }
			end
		end
		return nil
	end

	return {
		cast = cast,
		takeWater = function()
			local mean = if waterCount > 0 then waterSum / waterCount else 0
			waterSum, waterCount = 0, 0
			return mean
		end,
	}
end

return table.freeze(GroundQuery)
