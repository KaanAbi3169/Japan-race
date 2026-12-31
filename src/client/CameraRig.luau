--!strict
--[[
	Chase, hood, bumper and cockpit camera. Smoothing is exponential in time, hence independent
	of the frame rate. With reduced motion the field of view and the horizon stay constant.
]]
local Convert = require("@game/ReplicatedStorage/Redline/roblox/Convert")
local PhysicsTypes = require("@game/ReplicatedStorage/Redline/physics/Types")
local Units = require("@game/ReplicatedStorage/Redline/shared/Units")

local CameraRig = {}
CameraRig.__index = CameraRig

CameraRig.MODES = { "chase", "hood", "bumper", "cockpit" }

local FOV_BASE, FOV_GAIN = 62, 20 -- degrees, gain reached at 250 km/h
local TOP = 250 / 3.6

-- rad. The dials lie well below the horizon.
local COCKPIT_PITCH = math.rad(-6)

type Fields = {
	mode: number,
	eye: vector?, -- of the driver, m, in the frame of the meshes (ground, midway between the axles)
	reducedMotion: boolean,
	_params: RaycastParams,
	_yaw: number?, -- smoothed chase heading
	_height: number?, -- smoothed car height, studs
	_accel: number,
	_fov: number,
	_offsets: { CFrame },
	_tail: CFrame, -- of the look back out of the cockpit
	_ground: vector, -- from the root to the origin of the meshes, m
	_distance: number, -- m
	_lift: number,
}
export type CameraRig = typeof(setmetatable({} :: Fields, CameraRig))

function CameraRig.new(spec: PhysicsTypes.VehicleSpec, ignore: { Instance }): CameraRig
	local toFront = spec.wheelbase * (1 - spec.frontWeight)
	local middle = (spec.wheelbase * spec.frontWeight - toFront) / 2
	local nose = middle - spec.length / 2
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true
	local function at(x: number, height: number, z: number): CFrame
		return CFrame.new(Convert.studs(vector.create(x, height - spec.cgHeight, z)))
	end
	return setmetatable(
		{
			mode = 1,
			eye = nil,
			reducedMotion = false,
			_params = params,
			_yaw = nil,
			_height = nil,
			_accel = 0,
			_fov = FOV_BASE,
			_offsets = {
				CFrame.identity,
				at(0, spec.height * 0.86, -toFront * 0.35),
				at(0, spec.height * 0.42, nose - 0.05),
				-- Right-hand drive, until the eye point of the car is known
				at(spec.width * 0.2, spec.height * 0.84, middle + spec.length * 0.03),
			},
			-- Centre line, just above the boot and behind the last of the body: nothing of the car is in the way
			_tail = at(0, spec.height * 0.75, middle + spec.length / 2 + 0.15),
			_ground = vector.create(0, -spec.cgHeight, middle),
			_distance = spec.length * 0.5 + 3.1,
			_lift = spec.height * 1.15,
		} :: Fields,
		CameraRig
	)
end

function CameraRig.next(self: CameraRig): string
	self.mode = self.mode % #CameraRig.MODES + 1
	return CameraRig.MODES[self.mode]
end

-- After teleports: do not sweep across the map.
function CameraRig.snap(self: CameraRig)
	self._yaw, self._height = nil, nil
end

local function wrap(angle: number): number
	return (angle + math.pi) % (2 * math.pi) - math.pi
end

function CameraRig.update(self: CameraRig, root: BasePart, accelLong: number, lookBack: boolean, dt: number)
	local camera = workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Scriptable
	local frame = root.CFrame
	camera.Focus = frame -- a scriptable camera leaves this alone, but level of detail depends on it
	local velocity = Convert.meters(root.AssemblyLinearVelocity)
	local fraction = math.clamp(vector.magnitude(velocity) / TOP, 0, 1)

	local fov = if self.reducedMotion then FOV_BASE + 6 else FOV_BASE + FOV_GAIN * fraction
	self._fov += (fov - self._fov) * (1 - math.exp(-4 * dt))
	camera.FieldOfView = self._fov

	if self.mode ~= 1 then
		local cockpit = CameraRig.MODES[self.mode] == "cockpit"
		local offset = self._offsets[self.mode]
		if cockpit and lookBack then
			offset = self._tail
		elseif cockpit and self.eye then
			offset = CFrame.new(Convert.studs(self._ground + self.eye))
		end
		local view = frame * offset
		if self.reducedMotion then
			view = CFrame.lookAt(view.Position, view.Position + frame.LookVector)
		end
		if lookBack then
			view *= CFrame.Angles(0, math.pi, 0)
		elseif cockpit then
			view *= CFrame.Angles(COCKPIT_PITCH, 0, 0)
		end
		camera.CFrame = view
		return
	end

	-- Chase: follow a blend of heading and travel direction, so that slides stay visible.
	local look = frame.LookVector
	local heading = math.atan2(-look.X, -look.Z)
	local target = heading
	if vector.dot(velocity, Convert.toVector(look)) > 4 then
		local course = math.atan2(-velocity.x, -velocity.z)
		target = heading + math.clamp(wrap(course - heading), -0.6, 0.6) * 0.55
	end
	local yaw = self._yaw or target
	yaw += wrap(target - yaw) * (1 - math.exp(-(4 + 5 * fraction) * dt))
	self._yaw = yaw

	self._accel += (math.clamp(accelLong, -10, 10) - self._accel) * (1 - math.exp(-3 * dt))
	local stretch = if self.reducedMotion then 0 else self._accel * 0.035 + 0.5 * fraction
	-- Road bumps reach the camera damped.
	local height = self._height or frame.Position.Y
	height += (frame.Position.Y - height) * (1 - math.exp(-14 * dt))
	self._height = height

	local focus = Vector3.new(frame.Position.X, height, frame.Position.Z)
		+ Convert.studs(vector.create(0, self._lift * 0.62, 0))
	local direction = CFrame.Angles(0, if lookBack then yaw + math.pi else yaw, 0)
	local offset =
		direction:VectorToWorldSpace(Convert.studs(vector.create(0, self._lift * 0.55, self._distance + stretch)))
	local radius = 0.25 * Units.STUDS_PER_METER
	local hit = workspace:Spherecast(focus, radius, offset, self._params)
	if hit then
		offset = offset.Unit * math.max(hit.Distance, radius)
	end
	camera.CFrame = CFrame.lookAt(focus + offset, focus - offset * Vector3.new(0.6, 0, 0.6))
end

return CameraRig
