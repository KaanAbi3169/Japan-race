--!strict
-- Text of the interface; names and descriptions of cars and parts are in shared/localization/Garage. Add a language by adding a column; missing entries fall back to English.
local Garage = require("../shared/localization/Garage")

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
	["station.garage"] = { en = "Garage", de = "Werkstatt", ja = "ガレージ" },
	["station.station_square"] = { en = "Station street", de = "Bahnhofstraße", ja = "駅前通り" },
	["station.bypass"] = { en = "Bypass", de = "Umgehungsstraße", ja = "バイパス" },
	["station.shrine"] = { en = "Shrine", de = "Schrein", ja = "神社前" },
	["station.summit"] = { en = "Summit", de = "Passhöhe", ja = "峠頂上" },
	["station.riverside"] = { en = "Riverside road", de = "Uferstraße", ja = "川沿いの道" },
	["event.town_circuit"] = { en = "Town circuit", de = "Stadtrunde", ja = "市街地周回" },
	["event.town_circuit.note"] = {
		en = "One lap of 2.2 km around the town centre.",
		de = "Eine Runde von 2,2 km um die Innenstadt.",
		ja = "市街地を回る2.2 kmを1周。",
	},
	["event.pass_run"] = { en = "Pass run", de = "Passfahrt", ja = "峠越え" },
	["event.pass_run.note"] = {
		en = "6.2 km over the pass, from the shrine to the bypass.",
		de = "6,2 km über den Pass, vom Schrein bis zur Umgehungsstraße.",
		ja = "神社前から峠を越えてバイパスまで6.2 km。",
	},
	["event.ring_circuit"] = { en = "Ring circuit", de = "Ringrunde", ja = "外環周回" },
	["event.ring_circuit.note"] = {
		en = "One fast lap of 4.1 km on the bypass and the foothill road.",
		de = "Eine schnelle Runde von 4,1 km auf Umgehungs- und Hangstraße.",
		ja = "バイパスと山麓道路の高速4.1 kmを1周。",
	},
	["event.river_sprint"] = { en = "River sprint", de = "Flusssprint", ja = "リバースプリント" },
	["event.river_sprint.note"] = {
		en = "3.3 km along the river and across both bridges.",
		de = "3,3 km am Fluss entlang und über beide Brücken.",
		ja = "川沿いを走り2本の橋を渡る3.3 km。",
	},
	["event.quarter_mile"] = { en = "Quarter mile", de = "Viertelmeile", ja = "ゼロヨン" },
	["event.quarter_mile.note"] = {
		en = "402 m straight from a standing start.",
		de = "402 m geradeaus aus dem Stand.",
		ja = "停止状態から402 mの直線勝負。",
	},
	["event.oval_lap"] = { en = "Oval lap", de = "Ovalrunde", ja = "オーバル1周" },
	["event.oval_lap.note"] = {
		en = "One lap of the high-speed oval, up to 8 cars.",
		de = "Eine Runde im Hochgeschwindigkeitsoval, bis zu 8 Autos.",
		ja = "高速周回路を1周、最大8台。",
	},
	["race.starts_in"] = { en = "starts in", de = "Start in", ja = "開始まで" },
	["race.drivers"] = { en = "Drivers", de = "Fahrer", ja = "参加者" },
	["race.go"] = { en = "GO!", de = "LOS!", ja = "スタート！" },
	["race.place"] = { en = "Place", de = "Platz", ja = "順位" },
	["race.gate"] = { en = "Gate", de = "Tor", ja = "ゲート" },
	["race.missed"] = {
		en = "Gate missed: drive back through it",
		de = "Tor verpasst: zurück und hindurchfahren",
		ja = "ゲート未通過：戻って通過してください",
	},
	["race.waiting"] = {
		en = "waiting for the others",
		de = "warte auf die anderen",
		ja = "他の車を待っています",
	},
	["race.finished"] = { en = "Finished", de = "Im Ziel", ja = "ゴール" },
	["race.retired"] = { en = "Out of the race", de = "Ausgeschieden", ja = "リタイア" },
	["race.disqualified"] = { en = "Disqualified", de = "Disqualifiziert", ja = "失格" },
	["race.left"] = {
		en = "You left the race",
		de = "Du hast das Rennen verlassen",
		ja = "レースから離脱しました",
	},
	["touch.menu"] = { en = "MENU", de = "MENÜ", ja = "メニュー" },
	["menu.tab_races"] = { en = "Races", de = "Rennen", ja = "レース" },
	["menu.tab_cars"] = { en = "Garage", de = "Garage", ja = "ガレージ" },
	["menu.tab_dealer"] = { en = "Dealer", de = "Händler", ja = "ディーラー" },
	["menu.tab_parts"] = { en = "Parts", de = "Teile", ja = "パーツ" },
	["menu.tab_workshop"] = { en = "Workshop", de = "Werkstatt", ja = "整備" },
	["menu.reference"] = { en = "Good time", de = "Gute Zeit", ja = "目標タイム" },
	["menu.measuring"] = {
		en = "Your car is being measured…",
		de = "Dein Auto wird gerade vermessen…",
		ja = "車両を計測中…",
	},
	["menu.up_to"] = { en = "up to", de = "bis zu", ja = "最大" },
	["menu.enter"] = { en = "Join", de = "Teilnehmen", ja = "参加" },
	["menu.leave"] = { en = "Leave", de = "Verlassen", ja = "離脱" },
	["menu.races"] = { en = "Races", de = "Rennen", ja = "レース" },
	["menu.wins"] = { en = "Wins", de = "Siege", ja = "勝利" },
	["menu.parts"] = { en = "Parts", de = "Teile", ja = "パーツ" },
	["menu.sell"] = { en = "Sell", de = "Verkaufen", ja = "売却" },
	["menu.drive"] = { en = "Drive", de = "Fahren", ja = "乗る" },
	["menu.driving"] = { en = "Driving", de = "In Benutzung", ja = "使用中" },
	["menu.buy"] = { en = "Buy", de = "Kaufen", ja = "購入" },
	["menu.install"] = { en = "Install", de = "Einbauen", ja = "装着" },
	["menu.remove"] = { en = "Remove", de = "Ausbauen", ja = "取り外す" },
	["menu.cosmetic"] = { en = "Looks only", de = "Nur Optik", ja = "見た目のみ" },
	["menu.order"] = { en = "Order", de = "Beauftragen", ja = "依頼" },
	["menu.confirm"] = { en = "Sure?", de = "Sicher?", ja = "よろしいですか？" },
	["menu.waiting"] = {
		en = "Waiting for the garage…",
		de = "Warte auf die Garage…",
		ja = "ガレージを読み込み中…",
	},
	["menu.repair"] = { en = "Repair crash damage", de = "Unfallschaden reparieren", ja = "事故修理" },
	["menu.repair.note"] = {
		en = "Everything a crash bent or broke is made good.",
		de = "Alles, was ein Unfall verbogen oder zerstört hat, wird instand gesetzt.",
		ja = "事故による損傷をすべて直します。",
	},
	["menu.maintain"] = { en = "Service worn parts", de = "Verschleiß warten", ja = "消耗品の整備" },
	["menu.maintain.note"] = {
		en = "Replaces what mileage has worn out.",
		de = "Ersetzt, was durch Kilometer verschlissen ist.",
		ja = "走行で摩耗した部品を交換します。",
	},
	["menu.emergency"] = { en = "Emergency repair", de = "Notreparatur", ja = "応急修理" },
	["menu.emergency.note"] = {
		en = "Free: the car drives again, but not well.",
		de = "Kostenlos: Das Auto fährt wieder, aber nicht gut.",
		ja = "無料：走れる状態に戻しますが、性能は落ちたままです。",
	},
	["answer.buy"] = {
		en = "Bought. The car is in your garage.",
		de = "Gekauft. Das Auto steht in deiner Garage.",
		ja = "購入しました。ガレージにあります。",
	},
	["answer.sell"] = { en = "Sold", de = "Verkauft", ja = "売却しました" },
	["answer.select"] = {
		en = "The car is waiting in the paddock",
		de = "Das Auto steht im Fahrerlager bereit",
		ja = "車はパドックで待っています",
	},
	["answer.install"] = { en = "Installed", de = "Eingebaut", ja = "装着しました" },
	["answer.remove"] = { en = "Removed", de = "Ausgebaut", ja = "取り外しました" },
	["answer.repair"] = { en = "Repaired", de = "Repariert", ja = "修理しました" },
	["answer.maintain"] = { en = "Serviced", de = "Gewartet", ja = "整備しました" },
	["answer.emergency"] = {
		en = "The car drives again",
		de = "Das Auto fährt wieder",
		ja = "走れるようになりました",
	},
	["toast.cleared"] = {
		en = "Your car stood on the grid and was moved",
		de = "Dein Auto stand auf dem Startplatz und wurde versetzt",
		ja = "スタート位置にいたため車を移動しました",
	},
	["state.temporary"] = {
		en = "Progress cannot be loaded or saved right now. It is retried.",
		de = "Der Spielstand kann gerade nicht geladen oder gespeichert werden. Es wird weiter versucht.",
		ja = "現在セーブデータを読み書きできません。再試行しています。",
	},
	["kick.profile_lost"] = {
		en = "Your progress was opened on another server. Please join again.",
		de = "Dein Spielstand wurde auf einem anderen Server geöffnet. Bitte tritt neu bei.",
		ja = "セーブデータが別のサーバーで開かれました。もう一度参加してください。",
	},
}

function Localization.language(localeId: string): Language
	local prefix = string.lower(string.sub(localeId, 1, 2))
	return if prefix == "de" then "de" elseif prefix == "ja" then "ja" else "en"
end

-- Unknown keys are returned unchanged: numbers and units on signs need no translation.
function Localization.text(key: string, language: Language): string
	local entry = STRINGS[key] or Garage[key]
	return if entry then entry[language] or entry.en else key
end

Localization.STRINGS = STRINGS

return table.freeze(Localization)
