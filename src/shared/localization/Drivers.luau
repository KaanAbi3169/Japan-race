--!strict
-- Names of the opponents the server sends into a race: nicknames, no real persons. German and Japanese have not been
-- checked by native speakers yet.
local Drivers: { [string]: { [string]: string } } = {
	["driver.kingfisher"] = { en = "Kingfisher", de = "Eisvogel", ja = "カワセミ" },
	["driver.night_heron"] = { en = "Night Heron", de = "Nachtreiher", ja = "ゴイサギ" },
	["driver.swift"] = { en = "Swift", de = "Mauersegler", ja = "アマツバメ" },
	["driver.magpie"] = { en = "Magpie", de = "Elster", ja = "カササギ" },
	["driver.wagtail"] = { en = "Wagtail", de = "Bachstelze", ja = "セキレイ" },
	["driver.buzzard"] = { en = "Buzzard", de = "Bussard", ja = "ノスリ" },
	["driver.firefly"] = { en = "Firefly", de = "Glühwürmchen", ja = "ホタル" },
	["driver.dragonfly"] = { en = "Dragonfly", de = "Libelle", ja = "トンボ" },
	["driver.weasel"] = { en = "Weasel", de = "Wiesel", ja = "イタチ" },
	["driver.tanuki"] = { en = "Tanuki", de = "Tanuki", ja = "タヌキ" },
	["driver.maple"] = { en = "Maple", de = "Ahorn", ja = "モミジ" },
	["driver.lantern"] = { en = "Lantern", de = "Laterne", ja = "提灯" },
	["driver.drizzle"] = { en = "Drizzle", de = "Nieselregen", ja = "小雨" },
	["driver.thunder"] = { en = "Thunder", de = "Donner", ja = "雷鳴" },
	["driver.pebble"] = { en = "Pebble", de = "Kiesel", ja = "小石" },
	["driver.bamboo"] = { en = "Bamboo", de = "Bambus", ja = "竹" },
}

return Drivers
