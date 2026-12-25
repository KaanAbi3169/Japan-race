--!strict
--[[
	Prints every generated vehicle file to stdout; tools/export_vehicle_data.sh splits the stream
	(the luau CLI has no file access). Each file starts with a line "=== <path>".
]]
local Catalog = require("../src/vehicles/Catalog")
local Manufacturers = require("../src/vehicles/Manufacturers")
local Performance = require("../src/vehicles/Performance")
local SpecJson = require("../src/vehicles/SpecJson")
local TireCompounds = require("../src/vehicles/TireCompounds")
local Tuning = require("../src/vehicles/Tuning")

local FORMAT = 1

local function file(path: string, text: string)
	print(`=== {path}`)
	print(text)
end

-- Units / meaning per field name. A new spec field without an entry stops the export.
local FIELDS: { [string]: string } = {
	enginePosition = "front, mid or rear; front when absent",
	mass = "kg incl. driver",
	wheelbase = "m",
	trackFront = "m",
	trackRear = "m",
	cgHeight = "m above ground at rest",
	frontWeight = "static front share 0..1",
	inertia = "kg*m^2, principal: x pitch, y yaw, z roll",
	x = "kg*m^2",
	y = "kg*m^2",
	z = "kg*m^2",
	length = "m",
	width = "m",
	height = "m",
	wheelInertiaFront = "kg*m^2 per wheel",
	wheelInertiaRear = "kg*m^2 per wheel",
	maxSteerAngle = "rad, mean of both front wheels",
	steerRate = "1/s",
	ackermann = "0 parallel .. 1 full Ackermann",
	frontTire = "front tire",
	rearTire = "rear tire",
	frontSuspension = "front axle",
	rearSuspension = "rear axle",
	engine = "engine",
	gearbox = "gearbox",
	drivetrain = "drivetrain",
	brakes = "brakes",
	aero = "aerodynamics",
	fuelCapacity = "kg",
	id = "identifier",
	compound = "tire compound",
	radius = "m",
	peakMuLong = "friction coefficient",
	peakMuLat = "friction coefficient",
	nominalLoad = "N",
	loadSensitivity = "relative friction loss per +100 % load",
	peakSlipLong = "slip ratio",
	peakSlipLat = "sine of the slip angle",
	slideRatio = "sliding / peak friction",
	relaxationLong = "m",
	relaxationLat = "m",
	rollingResistance = "coefficient",
	optimalTemperature = "degC",
	temperatureWindow = "degC",
	wearRate = "wear per MJ of sliding energy",
	wetGrip = "friction multiplier on a damp road",
	treadDepth = "mm",
	optimalPressure = "bar",
	camberThrust = "slip equivalent per rad",
	springRate = "N/m at the wheel",
	freeLength = "m",
	travel = "m",
	bumpStopLength = "m",
	bumpStopRate = "N/m",
	dampingBump = "N*s/m",
	dampingRebound = "N*s/m",
	antiRollRate = "N/m",
	rollCenterHeight = "m",
	camber = "rad, negative = top leans inwards",
	camberGain = "rad/m",
	toe = "rad per wheel, positive = toe-in",
	name = "display name",
	aspiration = "na, turbo, supercharged or electric",
	displacement = "litres, combustion engines only",
	torqueCurve = "[rpm, N*m] pairs, full load without boost",
	idleRpm = "rpm",
	redlineRpm = "rpm",
	limiterRpm = "rpm",
	frictionTorque = "N*m",
	frictionPerRads = "N*m*s/rad",
	throttleResponse = "1/s",
	maxBoost = "bar gauge",
	boostGain = "relative torque gain per bar",
	boostThresholdRpm = "rpm",
	boostFullRpm = "rpm",
	spoolRate = "1/s",
	bsfc = "g/kWh",
	coolingCapacity = "W/K at 100 km/h",
	thermalMass = "J/K",
	overheatTemperature = "degC",
	kind = "manual, automatic or dct",
	ratios = "forward gear ratios",
	reverseRatio = "ratio",
	finalDrive = "ratio",
	shiftTime = "s",
	efficiency = "0..1",
	clutchCapacity = "N*m",
	upshiftRpm = "rpm",
	downshiftRpm = "rpm",
	layout = "fwd, rwd or awd",
	frontTorqueShare = "0..1, used by awd",
	front = "differential",
	rear = "differential",
	center = "differential",
	preload = "N*m",
	powerLock = "0..1",
	coastLock = "0..1",
	maxTorqueFront = "N*m per wheel",
	maxTorqueRear = "N*m per wheel",
	handbrakeTorque = "N*m per rear wheel",
	discMassFront = "kg",
	discMassRear = "kg",
	coolingRate = "1/s at 30 m/s",
	fadeStart = "degC",
	fadeEnd = "degC",
	dragArea = "m^2, Cd*A",
	liftAreaFront = "m^2, positive = downforce",
	liftAreaRear = "m^2, positive = downforce",
	sideArea = "m^2",
	referenceHeight = "m",
	groundEffect = "relative gain at zero height",
}
local INERTIA_OF = "kg*m^2 incl. flywheel"

local ENUMS: { [string]: { string } } = {
	aspiration = { "na", "turbo", "supercharged", "electric" },
	enginePosition = { "front", "mid", "rear" },
	kind = { "manual", "automatic", "dct" },
	layout = { "fwd", "rwd", "awd" },
	compound = TireCompounds.names(),
}
local OPTIONAL = { enginePosition = true, displacement = true }

-- JSON Schema of a value, derived from the real data so that it cannot fall behind the types.
local function describe(value: any, key: string?, parent: string?): any
	local schema: any = {}
	if key then
		local text = FIELDS[key]
		if not text then
			error(`tools/export_vehicle_data.luau: document the unit of spec field "{key}"`)
		end
		schema.description = if key == "inertia" and parent == "engine" then INERTIA_OF else text
		if ENUMS[key] then
			schema.enum = ENUMS[key]
		end
	end
	local kind = type(value)
	if kind == "vector" then
		value = { x = value.x, y = value.y, z = value.z }
		kind = "table"
	end
	if kind ~= "table" then
		schema.type = kind
		return schema
	elseif #value > 0 then
		schema.type = "array"
		schema.minItems = 1
		schema.items = describe(value[1])
		return schema
	end
	schema.type = "object"
	schema.additionalProperties = false
	schema.properties = {}
	schema.required = {}
	for name, child in value do
		schema.properties[name] = describe(child, name, key)
		if not OPTIONAL[name] then
			table.insert(schema.required, name)
		end
	end
	table.sort(schema.required)
	return schema
end

local function round(value: number?, digits: number): number?
	local scale = 10 ^ digits
	return if value then math.round(value * scale) / scale else nil
end

local performanceSource: { string } = {
	"--!strict",
	"-- GENERATED by tools/export_vehicle_data.sh from the vehicle simulation. Do not edit.",
	'local Performance = require("./Performance")',
	"",
	"local data: { [string]: { specFingerprint: string, result: Performance.Result } } = {",
}

local entries = Catalog.list()
for _, entry in entries do
	local r = Performance.measure(entry.spec)
	local result: any = {
		source = r.source,
		to100 = round(r.to100, 2),
		to200 = round(r.to200, 2),
		quarterMile = round(r.quarterMile, 2),
		quarterMileSpeed = round(r.quarterMileSpeed, 2),
		topSpeed = round(r.topSpeed, 1),
		braking100 = round(r.braking100, 1),
		braking200 = round(r.braking200, 1),
		lateralG = round(r.lateralG, 3),
		lateralLimitReached = r.lateralLimitReached,
		rollAngle = round(r.rollAngle, 4),
		understeer = round(r.understeer, 2),
	}
	local fingerprint = SpecJson.fingerprint(entry.spec)
	table.insert(performanceSource, `\t{entry.id} = \{`)
	table.insert(performanceSource, `\t\tspecFingerprint = "{fingerprint}",`)
	table.insert(performanceSource, "\t\tresult = {")
	for _, key in
		{
			"source",
			"to100",
			"to200",
			"quarterMile",
			"quarterMileSpeed",
			"topSpeed",
			"braking100",
			"braking200",
			"lateralG",
			"lateralLimitReached",
			"rollAngle",
			"understeer",
		}
	do
		local value = result[key]
		if value ~= nil then
			local text = if type(value) == "string" then `"{value}"` else tostring(value)
			table.insert(performanceSource, `\t\t\t{key} = {text},`)
		end
	end
	table.insert(performanceSource, "\t\t},")
	table.insert(performanceSource, "\t},")

	local index = Performance.index(result)
	result.performanceIndex = index
	result.rating = Performance.rating(index)
	local document: any = {
		format = FORMAT,
		id = entry.id,
		makerId = entry.makerId,
		family = entry.family,
		displayName = entry.displayName,
		descriptionKey = entry.descriptionKey,
		class = entry.class,
		year = entry.year,
		basePriceYen = entry.basePrice,
		modelCode = entry.modelCode,
		soldUsed = entry.soldUsed,
		initialOdometerKm = entry.initialOdometer,
		initialWear = entry.initialWear,
		specFingerprint = fingerprint,
		spec = entry.spec,
		performance = result,
	}
	file(`data/vehicles/{entry.id}.json`, SpecJson.encode(document, "  "))
end
table.insert(performanceSource, "}\n\nreturn data")
file("src/vehicles/PerformanceData.luau", table.concat(performanceSource, "\n"))

local text = { type = "string", minLength = 1 }
local positive = { type = "number", exclusiveMinimum = 0 }
local schema: any = {
	["$schema"] = "https://json-schema.org/draft/2020-12/schema",
	title = "REDLINE: JAPAN vehicle",
	description = "SI units. Body frame: +X right, +Y up, -Z forward. Generated by tools/export_vehicle_data.sh.",
	type = "object",
	additionalProperties = false,
	required = {
		"format",
		"id",
		"makerId",
		"family",
		"displayName",
		"descriptionKey",
		"class",
		"year",
		"basePriceYen",
		"modelCode",
		"soldUsed",
		"initialOdometerKm",
		"initialWear",
		"specFingerprint",
		"spec",
		"performance",
	},
	properties = {
		format = { const = FORMAT },
		id = { type = "string", pattern = "^[a-z][a-z0-9_]*$" },
		makerId = text,
		family = text,
		displayName = text,
		descriptionKey = text,
		class = { enum = { "starter", "city", "sport", "muscle", "performance_sedan", "exotic", "track" } },
		year = { type = "integer", minimum = 1950, maximum = 2035 },
		basePriceYen = { type = "integer", minimum = 1 },
		modelCode = { type = "string", pattern = "^[A-HJ-NPR-Z0-9]{5}$" },
		soldUsed = { type = "boolean" },
		initialOdometerKm = { type = "number", minimum = 0 },
		initialWear = { type = "number", minimum = 0, exclusiveMaximum = 1 },
		specFingerprint = {
			type = "string",
			pattern = "^[0-9a-f]{8}$",
			description = "FNV-1a of the canonical spec JSON",
		},
		spec = describe(entries[1].spec),
		performance = {
			type = "object",
			description = "Results of the vehicle simulation, not measurements in the game world.",
			additionalProperties = false,
			required = {
				"source",
				"topSpeed",
				"braking100",
				"braking200",
				"lateralG",
				"lateralLimitReached",
				"rollAngle",
				"performanceIndex",
				"rating",
			},
			properties = {
				source = { const = "simulated" },
				to100 = { type = "number", exclusiveMinimum = 0, description = "s, 0-100 km/h" },
				to200 = { type = "number", exclusiveMinimum = 0, description = "s, 0-200 km/h" },
				quarterMile = { type = "number", exclusiveMinimum = 0, description = "s" },
				quarterMileSpeed = { type = "number", exclusiveMinimum = 0, description = "m/s" },
				topSpeed = { type = "number", exclusiveMinimum = 0, description = "m/s" },
				braking100 = { type = "number", exclusiveMinimum = 0, description = "m, 100-0 km/h" },
				braking200 = { type = "number", exclusiveMinimum = 0, description = "m, 200-0 km/h" },
				lateralG = positive,
				lateralLimitReached = {
					type = "boolean",
					description = "false: lateralG is only a lower bound",
				},
				rollAngle = { type = "number", description = "rad" },
				understeer = { type = "number", description = "deg/g" },
				performanceIndex = { type = "integer", minimum = 0, maximum = 1000 },
				rating = { enum = { "E", "D", "C", "B", "A", "S", "X" } },
			},
		},
	},
}
file("data/schema/vehicle.schema.json", SpecJson.encode(schema, "  "))
file("data/manufacturers.json", SpecJson.encode({ format = FORMAT, manufacturers = Manufacturers.list() }, "  "))
file("data/tire_compounds.json", SpecJson.encode({ format = FORMAT, compounds = TireCompounds.compounds }, "  "))
file(
	"data/tuning.json",
	SpecJson.encode({ format = FORMAT, parts = Tuning.parts(), settings = Tuning.settings() }, "  ")
)
