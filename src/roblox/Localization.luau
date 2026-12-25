--!strict
-- All player-facing text. Add a language by adding a column; missing entries fall back to English.
local Localization = {}

export type Language = "en" | "de" | "ja"

Localization.KEY_ATTRIBUTE = "TextKey"
Localization.TAG = "RedlineLocalized"

local STRINGS: { [string]: { [string]: string } } = {
	["hud.speed_unit"] = { en = "km/h", de = "km/h", ja = "km/h" },
	["hud.boost"] = { en = "BOOST", de = "LADEDRUCK", ja = "ブースト" },
	["hud.damage"] = { en = "CONDITION", de = "ZUSTAND", ja = "車両状態" },
	["hud.temp"] = { en = "TIRES °C", de = "REIFEN °C", ja = "タイヤ °C" },
	["hud.engine"] = { en = "ENG", de = "MOT", ja = "ENG" },
	["hud.radiator"] = { en = "RAD", de = "KÜH", ja = "冷却" },
	["hud.gearbox"] = { en = "GBX", de = "GET", ja = "変速" },
	["hud.steering"] = { en = "STR", de = "LEN", ja = "操舵" },
	["hud.automatic"] = { en = "AUTO", de = "AUTO", ja = "AT" },
	["hud.manual"] = { en = "MANUAL", de = "MANUELL", ja = "MT" },
	["timer.title"] = { en = "MEASURED", de = "GEMESSEN", ja = "計測値" },
	["timer.to100"] = { en = "0-100", de = "0-100", ja = "0-100" },
	["timer.to200"] = { en = "100-200", de = "100-200", ja = "100-200" },
	["timer.quarter"] = { en = "1/4 mile", de = "1/4 Meile", ja = "1/4マイル" },
	["timer.brake"] = { en = "Brake 100-0", de = "Bremsweg 100-0", ja = "制動 100-0" },
	["timer.lap"] = { en = "Lap", de = "Runde", ja = "ラップ" },
	["timer.best"] = { en = "Best lap", de = "Beste Runde", ja = "ベスト" },
	["state.loading"] = {
		en = "Preparing test track…",
		de = "Teststrecke wird vorbereitet…",
		ja = "テストコースを準備中…",
	},
	["state.wait_server"] = { en = "server", de = "Server", ja = "サーバー" },
	["state.wait_track"] = { en = "track", de = "Strecke", ja = "コース" },
	["state.wait_car"] = { en = "car", de = "Fahrzeug", ja = "車両" },
	["state.wait_ready"] = { en = "release", de = "Freigabe", ja = "発進許可" },
	["state.error"] = {
		en = "The game could not start. Please send a picture of this text:",
		de = "Das Spiel konnte nicht starten. Bitte ein Bild dieses Textes schicken:",
		ja = "ゲームを開始できませんでした。この画面の画像を送ってください:",
	},
	["state.placeholder"] = {
		en = "DEV PLACEHOLDER BODY",
		de = "ENTWICKLUNGS-PLATZHALTER",
		ja = "開発用仮ボディ",
	},
	["state.not_simulating"] = {
		en = "Waiting for vehicle control",
		de = "Warte auf Fahrzeugkontrolle",
		ja = "車両制御を待機中",
	},
	["toast.reset"] = { en = "Car reset", de = "Fahrzeug zurückgesetzt", ja = "車両をリセットしました" },
	["toast.corrected"] = {
		en = "Position corrected by the server",
		de = "Position vom Server korrigiert",
		ja = "サーバーが位置を補正しました",
	},
	["toast.assists"] = { en = "Assists", de = "Fahrhilfen", ja = "アシスト" },
	["toast.assists_full"] = { en = "full", de = "voll", ja = "フル" },
	["toast.assists_sport"] = { en = "sport", de = "Sport", ja = "スポーツ" },
	["toast.assists_off"] = { en = "off", de = "aus", ja = "オフ" },
	["toast.camera"] = { en = "Camera", de = "Kamera", ja = "カメラ" },
	["camera.chase"] = { en = "chase", de = "Verfolger", ja = "追従" },
	["camera.hood"] = { en = "hood", de = "Motorhaube", ja = "ボンネット" },
	["camera.bumper"] = { en = "bumper", de = "Stoßstange", ja = "バンパー" },
	["camera.cockpit"] = { en = "cockpit", de = "Cockpit", ja = "コックピット" },
	["touch.gas"] = { en = "GAS", de = "GAS", ja = "アクセル" },
	["touch.brake"] = { en = "BRAKE", de = "BREMSE", ja = "ブレーキ" },
	["touch.handbrake"] = { en = "P", de = "P", ja = "P" },
	["touch.reset"] = { en = "RESET", de = "RESET", ja = "復帰" },
	["touch.camera"] = { en = "CAM", de = "KAM", ja = "視点" },
	["touch.station"] = { en = "TEST", de = "TEST", ja = "テスト" },
	["touch.panel"] = { en = "DATA", de = "DATEN", ja = "データ" },
	["touch.assists"] = { en = "AIDS", de = "HILFEN", ja = "補助" },
	["touch.lights"] = { en = "LIGHT", de = "LICHT", ja = "ライト" },
	["station.apron"] = { en = "Paddock", de = "Fahrerlager", ja = "パドック" },
	["station.dragstrip"] = { en = "Dragstrip", de = "Beschleunigungsstreifen", ja = "ドラッグストリップ" },
	["station.oval"] = { en = "High-speed oval", de = "Hochgeschwindigkeitsoval", ja = "高速周回路" },
	["station.brake_lane"] = { en = "Brake lane", de = "Bremsstrecke", ja = "制動試験路" },
	["station.skidpad"] = { en = "Skidpad R50", de = "Kreisbahn R50", ja = "定常円 R50" },
	["station.slalom"] = { en = "Slalom 18 m", de = "Slalom 18 m", ja = "スラローム 18 m" },
	["station.slopes"] = { en = "Slopes 5/10/20 %", de = "Steigungen 5/10/20 %", ja = "登坂路 5/10/20 %" },
	["station.pads"] = { en = "Low-grip pads", de = "Niedriggriff-Flächen", ja = "低摩擦路" },
	["station.slope_5"] = { en = "Slope 5 %", de = "Steigung 5 %", ja = "登坂路 5 %" },
	["station.slope_10"] = { en = "Slope 10 %", de = "Steigung 10 %", ja = "登坂路 10 %" },
	["station.slope_20"] = { en = "Slope 20 %", de = "Steigung 20 %", ja = "登坂路 20 %" },
	["station.rough_road"] = { en = "Rough road", de = "Schlechtwegstrecke", ja = "悪路" },
	["station.gravel"] = { en = "Gravel", de = "Schotter", ja = "砂利路" },
	["station.snow"] = { en = "Snow", de = "Schnee", ja = "雪路" },
	["station.ice"] = { en = "Ice", de = "Eis", ja = "氷路" },
	["station.wet"] = { en = "Wet asphalt", de = "Nasser Asphalt", ja = "湿潤路" },
	["station.skidpad_road"] = { en = "To the skidpad", de = "Zur Kreisbahn", ja = "定常円へ" },
	["station.crash_lane"] = { en = "Crash test", de = "Crashtest", ja = "衝突試験" },
	["station.rollover"] = { en = "Rollover pad", de = "Überschlagtest", ja = "横転試験" },
}

function Localization.language(localeId: string): Language
	local prefix = string.lower(string.sub(localeId, 1, 2))
	return if prefix == "de" then "de" elseif prefix == "ja" then "ja" else "en"
end

-- Unknown keys are returned unchanged: numbers and units on signs need no translation.
function Localization.text(key: string, language: Language): string
	local entry = STRINGS[key]
	return if entry then entry[language] or entry.en else key
end

Localization.STRINGS = STRINGS

return table.freeze(Localization)
