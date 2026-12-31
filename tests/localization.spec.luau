--!strict
local Catalog = require("../src/vehicles/Catalog")
local Drivers = require("../src/shared/localization/Drivers")
local Garage = require("../src/shared/localization/Garage")
local Interface = require("../src/roblox/Localization")
local Police = require("../src/shared/localization/Police")
local T = require("./support/T")
local Tuning = require("../src/vehicles/Tuning")

local LANGUAGES = { "en", "de", "ja" }

T.test("every text exists in every language", function()
	local files: { [string]: { [string]: { [string]: string } } } =
		{ Garage = Garage, Drivers = Drivers, Police = Police, Interface = Interface.STRINGS }
	for name, strings in files do
		for key, entry in strings do
			for _, language in LANGUAGES do
				local text = entry[language]
				T.truthy(type(text) == "string" and #text > 0, `{name}: {key} has no "{language}"`)
				T.truthy(text == string.match(text, "^%s*(.-)%s*$"), `{name}: {key} has stray spaces`)
			end
		end
	end
end)

T.test("no key is defined in two files", function()
	for key in Garage do
		T.equal(Interface.STRINGS[key], nil, key)
	end
end)

T.test("every car, part and setting of the data has a text, and no text is left over", function()
	local expected: { [string]: boolean } = {}
	for _, entry in Catalog.list() do
		expected[entry.descriptionKey] = true
	end
	for _, part in Tuning.parts() do
		expected[part.nameKey] = true
	end
	for _, setting in Tuning.settings() do
		expected[`setting.{setting.key}`] = true
	end
	for key in expected do
		T.truthy(Garage[key], `missing {key}`)
	end
	for key in Garage do
		T.truthy(expected[key] or string.match(key, "^refusal%."), `unused {key}`)
	end
end)

T.finish()
