--!strict
--[[
	Fictional car makers of the REDLINE: JAPAN universe. Texts are the English source for
	localisation (key prefix "maker.<id>."). Families marked "planned" have no drivable car yet.
	Name checks and their limits are documented in VEHICLE_DESIGN_BIBLE.md.
]]
export type Family = { name: string, role: string, status: "available" | "planned" }

export type Manufacturer = {
	id: string,
	name: string,
	vinCode: string, -- characters 2-3 of the fictional VIN
	country: string,
	founded: number,
	segment: string,
	logo: string,
	philosophy: string,
	history: string,
	families: { Family },
	classes: { string },
	enginePhilosophy: string,
	pricePosition: "budget" | "mid" | "upper" | "premium" | "luxury" | "bespoke",
	priceRange: { number }, -- yen, new-car list prices {low, high}
	tuningCharacter: string,
	signature: { string },
}

local Manufacturers = {}

local list: { Manufacturer } = {
	{
		id = "kobune",
		name = "Kobune",
		vinCode = "KB",
		country = "Japan",
		founded = 1954,
		segment = "budget_urban",
		logo = "A folded-paper boat reduced to three strokes, riding on a single wave line inside a soft square.",
		philosophy = "Small outside, honest inside. Every part has to earn its weight, its price and its place.",
		history = "Started with three-wheeled harbour delivery carts and grew up with the narrow streets behind "
			.. "the docks. Its rear-drive saloons of the 1980s became the cars a generation learned to drive in.",
		families = {
			{ name = "Tomari", role = "front-drive city hatchback", status = "available" },
			{ name = "Hiyori", role = "compact saloon, rear-drive until 1994", status = "available" },
			{ name = "Hakobu", role = "microvan and delivery van", status = "planned" },
		},
		classes = { "city", "starter" },
		enginePhilosophy = "Small naturally aspirated fours, long service intervals, no expensive materials.",
		pricePosition = "budget",
		priceRange = { 980000, 2200000 },
		tuningCharacter = "Tiny power gains, huge return on weight, tires and dampers. Cheap parts, forgiving limits.",
		signature = {
			"Round-cornered square headlamps set wide apart",
			"Upright glasshouse with a body-coloured C-pillar step",
			"Single wave crease along the lower door",
		},
	},
	{
		id = "tsurugane",
		name = "Tsurugane",
		vinCode = "TG",
		country = "Japan",
		founded = 1948,
		segment = "japanese_sports",
		logo = "A temple-bell silhouette split by one vertical blade-like highlight.",
		philosophy = "Balance first, then response, then power. The driver should finish the car.",
		history = "A bell foundry turned gearbox supplier that built its first coupe to prove its own transmissions. "
			.. "Mountain-road test drives on the night shift became company folklore and, later, company policy.",
		families = {
			{ name = "Yoiyami", role = "rear-drive turbo coupe", status = "available" },
			{ name = "Hayabiki", role = "all-wheel-drive homologation saloon", status = "planned" },
			{ name = "Suzune", role = "lightweight roadster", status = "planned" },
		},
		classes = { "sport" },
		enginePhilosophy = "Compact turbo fours with strong bottom ends; response is valued above peak output.",
		pricePosition = "mid",
		priceRange = { 3200000, 7800000 },
		tuningCharacter = "The richest tuning tree: turbo, cooling, clutch and differential upgrades build on each other.",
		signature = {
			"Bell-curve shoulder line rising over the rear wheel",
			"One slim tail lamp per side that repeats the shoulder curve",
			"Wide low intake between two upright corner intakes",
		},
	},
	{
		id = "kaltenrode",
		name = "Kaltenrode",
		vinCode = "KR",
		country = "Germany",
		founded = 1927,
		segment = "european_performance",
		logo = "Two interlocking right-angle brackets forming an abstract gate, monochrome.",
		philosophy = "Cross a continent at full speed and arrive rested.",
		history = "Built long-distance railcars before turning to touring saloons. The first all-wheel-drive "
			.. "Markgraf was developed for alpine passes and never lost its winter manners.",
		families = {
			{ name = "Markgraf", role = "all-wheel-drive performance saloon", status = "available" },
			{ name = "Landvogt", role = "fast estate", status = "planned" },
			{ name = "Eilbote", role = "compact sports saloon", status = "planned" },
		},
		classes = { "performance_sedan" },
		enginePhilosophy = "Twin-turbo sixes and eights with a flat torque plateau, tuned for sustained load.",
		pricePosition = "premium",
		priceRange = { 8900000, 24000000 },
		tuningCharacter = "Electronics and boost unlock torque quickly; mass, clutch and heat become the limit.",
		signature = {
			"Closed nose above one low, full-width intake",
			"Straight rail-like waist line from lamp to lamp",
			"L-shaped daytime running light signature",
		},
	},
	{
		id = "ridgemark",
		name = "Ridgemark",
		vinCode = "RM",
		country = "United States",
		founded = 1939,
		segment = "american_muscle",
		logo = "A three-peak ridge line stamped into a horizontal steel bar.",
		philosophy = "Displacement is the simplest answer. Make it loud, make it last, make it affordable.",
		history = "A farm-truck builder whose test drivers kept racing the prototypes on dry lakes. The first Saltpan "
			.. "was a truck engine in the lightest body the factory had left.",
		families = {
			{ name = "Saltpan", role = "rear-drive muscle coupe", status = "available" },
			{ name = "Homestead", role = "full-size pickup", status = "planned" },
			{ name = "Longhaul", role = "large rear-drive saloon", status = "planned" },
		},
		classes = { "muscle" },
		enginePhilosophy = "Large naturally aspirated V8s, low revs, thick castings, superchargers as an option.",
		pricePosition = "mid",
		priceRange = { 5200000, 11800000 },
		tuningCharacter = "Loves superchargers and drag gearing; needs tires, dampers and brakes to match.",
		signature = {
			"Dark shadow gap in the nose, each lamp outside it in its own bolted box",
			"Twin longitudinal hood ridges",
			"Level roof, then one straight slope down to an upright tailgate",
		},
	},
	{
		id = "veltrani",
		name = "Veltrani",
		vinCode = "VT",
		country = "Italy",
		founded = 1961,
		segment = "italian_exotic",
		logo = "A stooping falcon drawn as a single unbroken ribbon, open at the tail.",
		philosophy = "Theatre with a purpose: if it does not cool, cut air or make noise, remove it.",
		history = "Founded by a wind-instrument maker and a tool-maker who agreed only on the engine sound. "
			.. "Production has never exceeded two cars a day.",
		families = {
			{ name = "Falcetta", role = "mid-engine V10 berlinetta", status = "available" },
			{ name = "Notturna", role = "front-engine V12 grand tourer", status = "planned" },
		},
		classes = { "exotic" },
		enginePhilosophy = "High-revving naturally aspirated V10 and V12 engines with individual throttles.",
		pricePosition = "luxury",
		priceRange = { 28000000, 62000000 },
		tuningCharacter = "Little headroom in the engine; gains come from aero, tires and chassis set-up.",
		signature = {
			"Single-arc roof line from windscreen to tail",
			"Feather-shaped side intakes behind the doors",
			"Five exhaust pipes in a falling row, like a pan flute",
		},
	},
	{
		id = "averline",
		name = "Averline",
		vinCode = "AV",
		country = "United Kingdom",
		founded = 1919,
		segment = "international_premium",
		logo = "A thin horizon line crossing an open circle at one third of its height.",
		philosophy = "Silence is a performance figure.",
		history = "Outfitters of ocean liners who moved ashore with their upholsterers. Best known for grand "
			.. "saloons that hide very serious engineering.",
		families = {
			{ name = "Aldermoor", role = "luxury saloon", status = "planned" },
			{ name = "Halcyon Tourer", role = "electric grand tourer", status = "planned" },
			{ name = "Highmoor", role = "luxury sport utility", status = "planned" },
		},
		classes = { "premium" },
		enginePhilosophy = "Refined sixes and electric drive units; torque without audible effort.",
		pricePosition = "luxury",
		priceRange = { 14000000, 48000000 },
		tuningCharacter = "Comfort-biased. Weight reduction is difficult, chassis electronics are powerful.",
		signature = {
			"Uninterrupted horizon light bar front and rear",
			"Long dash-to-axle ratio with a chrome-free waist",
			"Two-tone split at the shoulder line",
		},
	},
	{
		id = "vaucresse",
		name = "Atelier Vaucresse",
		vinCode = "VC",
		country = "France",
		founded = 2006,
		segment = "hypercar_atelier",
		logo = "Seven fine radial lines converging on an empty centre, like a clock without hands.",
		philosophy = "One car, one owner, one record attempt.",
		history = "A watchmaker's prototype shop that accepted a bet about a land-speed record. Each chassis is "
			.. "numbered and re-certified by the atelier after every record run.",
		families = {
			{ name = "Point du Jour", role = "hybrid hypercar", status = "planned" },
			{ name = "Zenith", role = "track-only record car", status = "planned" },
		},
		classes = { "hyper" },
		enginePhilosophy = "Small-series twin-turbo V8 with electric front axle; every engine signed by its builder.",
		pricePosition = "bespoke",
		priceRange = { 180000000, 420000000 },
		tuningCharacter = "Factory-only programme upgrades with strict prerequisites; extreme running costs.",
		signature = {
			"Exposed skeleton spine visible through the engine cover",
			"Watch-bezel wheel rims",
			"Active tail made of seven separate blades",
		},
	},
	{
		id = "shiranami",
		name = "Shiranami Racing Works",
		vinCode = "SR",
		country = "Japan",
		founded = 1973,
		segment = "motorsport_builder",
		logo = "Two offset white wave crests on a dark number-plate roundel.",
		philosophy = "If it survives a 24-hour race, it may have a licence plate.",
		history = "A seaside race team that sold copies of its own club racer to pay for tires. The road-legal "
			.. "version exists because one customer insisted on driving home.",
		families = {
			{ name = "Isoshigi", role = "open two-seat track car", status = "available" },
			{ name = "Oozora", role = "one-make GT race car", status = "planned" },
		},
		classes = { "track" },
		enginePhilosophy = "Naturally aspirated racing fours, dry sump, rebuilt by hours instead of kilometres.",
		pricePosition = "upper",
		priceRange = { 7900000, 32000000 },
		tuningCharacter = "Everything is adjustable. Set-up beats power.",
		signature = {
			"Exposed front suspension under cycle wings",
			"Roll hoop shaped like a breaking wave",
			"Number roundel as a permanent design element",
		},
	},
}

local byId: { [string]: Manufacturer } = {}
for _, maker in list do
	byId[maker.id] = maker
end

function Manufacturers.list(): { Manufacturer }
	return table.clone(list)
end

function Manufacturers.get(id: string): Manufacturer?
	return byId[id]
end

return table.freeze(Manufacturers)
