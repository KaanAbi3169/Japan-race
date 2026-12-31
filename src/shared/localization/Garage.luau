--!strict
-- Texts of garage, dealer and workshop. German and Japanese have not been checked by native speakers yet.
local Garage: { [string]: { [string]: string } } = {
	-- cars
	["vehicle.kobune_hiyori_1600.description"] = {
		en = "An old rear-driven saloon with little power and an honest chassis. High mileage, low price, and room to learn.",
		de = "Eine alte Limousine mit Heckantrieb, wenig Leistung und ehrlichem Fahrwerk. Viele Kilometer, kleiner Preis, viel zu lernen.",
		ja = "非力ながら素直な足まわりを持つ後輪駆動の旧いセダン。走行距離は多いが安く、腕を磨くには最適。",
	},
	["vehicle.kobune_tomari.description"] = {
		en = "A light city car with front-wheel drive. It keeps its speed through corners because it has little to gain on the straights.",
		de = "Ein leichter Stadtwagen mit Frontantrieb. Er lebt vom Schwung in der Kurve, nicht von der Geraden.",
		ja = "前輪駆動の軽い街乗りカー。直線ではなくコーナーの勢いで走らせる一台。",
	},
	["vehicle.tsurugane_yoiyami_rs.description"] = {
		en = "A turbocharged coupe with rear-wheel drive and slim tail lamps that follow its shoulder line. The boost arrives late and rewards a patient right foot.",
		de = "Ein Turbo-Coupé mit Heckantrieb und schmalen Rückleuchten, die der Schulterlinie folgen. Der Ladedruck kommt spät und belohnt einen geduldigen Gasfuß.",
		ja = "ショルダーラインに沿う細いテールランプを持つ後輪駆動ターボクーペ。遅れて立ち上がるブーストを待てる者に応える。",
	},
	["vehicle.ridgemark_saltpan_70.description"] = {
		en = "Seven litres, eight cylinders, rear-wheel drive. It has torque at any speed and never enough rear tire.",
		de = "Sieben Liter, acht Zylinder, Heckantrieb. Drehmoment in jeder Lage und nie genug Hinterreifen.",
		ja = "7リッターV8の後輪駆動。どの回転からも太いトルクが出て、後輪はいつも悲鳴を上げる。",
	},
	["vehicle.shiranami_isoshigi.description"] = {
		en = "A mid-engined track car of 640 kg. Little mass, a lot of grip, no comfort.",
		de = "Ein Streckenwagen mit Mittelmotor und 640 kg. Wenig Masse, viel Grip, kein Komfort.",
		ja = "車重640 kgのミッドシップ・トラックカー。軽さとグリップがすべてで、快適さはない。",
	},
	["vehicle.kaltenrode_markgraf_v8.description"] = {
		en = "A heavy saloon with a twin-turbo V8 and all-wheel drive. It launches without drama and carries its weight into every braking zone.",
		de = "Eine schwere Limousine mit Biturbo-V8 und Allradantrieb. Sie startet ohne Mühe und trägt ihr Gewicht in jede Bremszone.",
		ja = "ツインターボV8と四輪駆動の大型セダン。発進は楽だが、ブレーキのたびに重さを思い知る。",
	},
	["vehicle.veltrani_falcetta.description"] = {
		en = "A mid-engined exotic whose engine wants high revs. Fast, precise and expensive to repair.",
		de = "Ein Exot mit Mittelmotor, der hohe Drehzahlen verlangt. Schnell, präzise und teuer in der Reparatur.",
		ja = "高回転を求めるミッドシップのエキゾチックカー。速く、正確で、修理は高くつく。",
	},

	-- tuning parts
	["part.engine_blueprint.name"] = {
		en = "Blueprinted engine",
		de = "Feingewuchteter Motor",
		ja = "精密組みエンジン",
	},
	["part.engine_forged.name"] = {
		en = "Forged engine internals",
		de = "Geschmiedete Motorteile",
		ja = "鍛造エンジン内部パーツ",
	},
	["part.camshaft_sport.name"] = {
		en = "Sport camshafts",
		de = "Sportnockenwellen",
		ja = "スポーツカムシャフト",
	},
	["part.turbo_hybrid.name"] = { en = "Hybrid turbo", de = "Hybrid-Turbolader", ja = "ハイブリッドターボ" },
	["part.turbo_big.name"] = { en = "Large turbo", de = "Großer Turbolader", ja = "大型タービン" },
	["part.turbo_conversion.name"] = { en = "Turbo conversion", de = "Turbo-Umbau", ja = "ターボ化キット" },
	["part.supercharger_kit.name"] = {
		en = "Supercharger kit",
		de = "Kompressor-Kit",
		ja = "スーパーチャージャーキット",
	},
	["part.intake_sport.name"] = { en = "Sport intake", de = "Sportansaugung", ja = "スポーツ吸気" },
	["part.intake_race.name"] = { en = "Race intake", de = "Rennansaugung", ja = "レース用吸気" },
	["part.exhaust_sport.name"] = { en = "Sport exhaust", de = "Sportauspuff", ja = "スポーツマフラー" },
	["part.exhaust_race.name"] = { en = "Race exhaust", de = "Rennauspuff", ja = "レース用マフラー" },
	["part.ecu_stage1.name"] = { en = "Engine map, stage 1", de = "Motorsteuerung Stufe 1", ja = "ECU ステージ1" },
	["part.ecu_stage2.name"] = { en = "Engine map, stage 2", de = "Motorsteuerung Stufe 2", ja = "ECU ステージ2" },
	["part.ecu_stage3.name"] = { en = "Engine map, stage 3", de = "Motorsteuerung Stufe 3", ja = "ECU ステージ3" },
	["part.cooling_sport.name"] = { en = "Sport radiator", de = "Sportkühler", ja = "スポーツラジエーター" },
	["part.cooling_race.name"] = { en = "Race radiator", de = "Rennkühler", ja = "レース用ラジエーター" },
	["part.flywheel_light.name"] = {
		en = "Lightweight flywheel",
		de = "Leichtes Schwungrad",
		ja = "軽量フライホイール",
	},
	["part.clutch_sport.name"] = { en = "Sport clutch", de = "Sportkupplung", ja = "スポーツクラッチ" },
	["part.clutch_race.name"] = { en = "Race clutch", de = "Rennkupplung", ja = "レース用クラッチ" },
	["part.gearbox_close.name"] = {
		en = "Close-ratio gearbox",
		de = "Eng gestuftes Getriebe",
		ja = "クロスミッション",
	},
	["part.gearbox_sequential.name"] = {
		en = "Sequential gearbox",
		de = "Sequenzielles Getriebe",
		ja = "シーケンシャルミッション",
	},
	["part.final_drive_short.name"] = {
		en = "Short final drive",
		de = "Kurze Achsübersetzung",
		ja = "ローギアード ファイナル",
	},
	["part.final_drive_long.name"] = {
		en = "Long final drive",
		de = "Lange Achsübersetzung",
		ja = "ハイギアード ファイナル",
	},
	["part.final_drive_adjustable.name"] = {
		en = "Adjustable final drive",
		de = "Einstellbare Achsübersetzung",
		ja = "調整式ファイナル",
	},
	["part.diff_front_lsd.name"] = {
		en = "Front limited-slip differential",
		de = "Sperrdifferenzial vorn",
		ja = "フロントLSD",
	},
	["part.diff_rear_lsd.name"] = {
		en = "Rear limited-slip differential",
		de = "Sperrdifferenzial hinten",
		ja = "リアLSD",
	},
	["part.diff_rear_2way.name"] = {
		en = "Two-way rear differential",
		de = "2-Wege-Sperre hinten",
		ja = "リア2ウェイLSD",
	},
	["part.diff_center_active.name"] = {
		en = "Active centre differential",
		de = "Aktives Mitteldifferenzial",
		ja = "アクティブセンターデフ",
	},
	["part.suspension_sport.name"] = {
		en = "Sport suspension",
		de = "Sportfahrwerk",
		ja = "スポーツサスペンション",
	},
	["part.suspension_coilover.name"] = {
		en = "Coilover suspension",
		de = "Gewindefahrwerk",
		ja = "車高調サスペンション",
	},
	["part.suspension_race.name"] = {
		en = "Race suspension",
		de = "Rennfahrwerk",
		ja = "レース用サスペンション",
	},
	["part.anti_roll_sport.name"] = {
		en = "Adjustable anti-roll bars",
		de = "Einstellbare Stabilisatoren",
		ja = "調整式スタビライザー",
	},
	["part.alignment_kit.name"] = {
		en = "Alignment kit",
		de = "Spur- und Sturz-Kit",
		ja = "アライメント調整キット",
	},
	["part.brake_pads_sport.name"] = {
		en = "Sport brake pads",
		de = "Sportbremsbeläge",
		ja = "スポーツブレーキパッド",
	},
	["part.brakes_big.name"] = { en = "Big brake kit", de = "Große Bremsanlage", ja = "大径ブレーキキット" },
	["part.tires_economy.name"] = { en = "Economy tires", de = "Sparreifen", ja = "エコタイヤ" },
	["part.tires_touring.name"] = { en = "Touring tires", de = "Tourenreifen", ja = "ツーリングタイヤ" },
	["part.tires_sport.name"] = { en = "Sport tires", de = "Sportreifen", ja = "スポーツタイヤ" },
	["part.tires_semi_slick.name"] = { en = "Semi-slick tires", de = "Semi-Slicks", ja = "セミスリックタイヤ" },
	["part.tires_slick.name"] = { en = "Slick tires", de = "Slicks", ja = "スリックタイヤ" },
	["part.tires_rain.name"] = { en = "Rain tires", de = "Regenreifen", ja = "レインタイヤ" },
	["part.wheels_forged.name"] = { en = "Forged wheels", de = "Schmiedefelgen", ja = "鍛造ホイール" },
	["part.tire_width_20.name"] = { en = "Tires 20 mm wider", de = "Reifen 20 mm breiter", ja = "タイヤ幅 +20 mm" },
	["part.tire_width_40.name"] = { en = "Tires 40 mm wider", de = "Reifen 40 mm breiter", ja = "タイヤ幅 +40 mm" },
	["part.aero_front_lip.name"] = { en = "Front lip", de = "Frontlippe", ja = "フロントリップ" },
	["part.aero_front_splitter.name"] = {
		en = "Front splitter",
		de = "Frontsplitter",
		ja = "フロントスプリッター",
	},
	["part.aero_rear_ducktail.name"] = {
		en = "Ducktail spoiler",
		de = "Bürzelspoiler",
		ja = "ダックテールスポイラー",
	},
	["part.aero_rear_wing.name"] = { en = "Rear wing", de = "Heckflügel", ja = "リアウイング" },
	["part.underbody_flat.name"] = {
		en = "Flat underbody",
		de = "Glatter Unterboden",
		ja = "フラットアンダーボディ",
	},
	["part.weight_interior.name"] = { en = "Stripped interior", de = "Ausgeräumter Innenraum", ja = "内装軽量化" },
	["part.weight_panels.name"] = {
		en = "Light body panels",
		de = "Leichte Karosserieteile",
		ja = "軽量ボディパネル",
	},
	["part.weight_race_shell.name"] = { en = "Race shell", de = "Rennkarosserie", ja = "レース用軽量ボディ" },
	["part.paint_custom.name"] = { en = "Custom paint", de = "Sonderlackierung", ja = "カスタムペイント" },
	["part.livery_team.name"] = { en = "Team livery", de = "Team-Design", ja = "チームカラーリング" },
	["part.window_tint.name"] = { en = "Window tint", de = "Scheibentönung", ja = "ウィンドウフィルム" },
	["part.underglow_led.name"] = { en = "LED underglow", de = "LED-Unterbodenlicht", ja = "LEDアンダーライト" },
	["part.seat_trim_fabric.name"] = {
		en = "Fabric seat trim",
		de = "Stoffsitzbezug",
		ja = "ファブリックシート",
	},

	-- settings
	["setting.boost"] = { en = "Boost pressure", de = "Ladedruck", ja = "ブースト圧" },
	["setting.finalDrive"] = { en = "Final drive", de = "Achsübersetzung", ja = "ファイナルギア比" },
	["setting.diffPower"] = {
		en = "Differential lock under power",
		de = "Sperrwirkung unter Zug",
		ja = "LSD 加速側",
	},
	["setting.diffCoast"] = { en = "Differential lock on overrun", de = "Sperrwirkung im Schub", ja = "LSD 減速側" },
	["setting.centerSplit"] = { en = "Torque share, front", de = "Drehmomentanteil vorn", ja = "前輪トルク配分" },
	["setting.springFront"] = { en = "Front springs", de = "Federn vorn", ja = "フロントばね" },
	["setting.springRear"] = { en = "Rear springs", de = "Federn hinten", ja = "リアばね" },
	["setting.damperFront"] = { en = "Front dampers", de = "Dämpfer vorn", ja = "フロントダンパー" },
	["setting.damperRear"] = { en = "Rear dampers", de = "Dämpfer hinten", ja = "リアダンパー" },
	["setting.rideHeight"] = { en = "Ride height", de = "Fahrzeughöhe", ja = "車高" },
	["setting.antiRollFront"] = {
		en = "Front anti-roll bar",
		de = "Stabilisator vorn",
		ja = "フロントスタビライザー",
	},
	["setting.antiRollRear"] = {
		en = "Rear anti-roll bar",
		de = "Stabilisator hinten",
		ja = "リアスタビライザー",
	},
	["setting.camberFront"] = { en = "Front camber", de = "Sturz vorn", ja = "フロントキャンバー" },
	["setting.camberRear"] = { en = "Rear camber", de = "Sturz hinten", ja = "リアキャンバー" },
	["setting.toeFront"] = { en = "Front toe", de = "Spur vorn", ja = "フロントトー" },
	["setting.toeRear"] = { en = "Rear toe", de = "Spur hinten", ja = "リアトー" },
	["setting.brakeBias"] = { en = "Brake balance", de = "Bremskraftverteilung", ja = "ブレーキバランス" },
	["setting.wingAngle"] = { en = "Wing angle", de = "Flügelwinkel", ja = "ウイング角度" },

	-- refusals
	["refusal.not_enough_money"] = { en = "Not enough money", de = "Nicht genug Geld", ja = "お金が足りません" },
	["refusal.nothing_to_do"] = {
		en = "Nothing to do here",
		de = "Hier gibt es nichts zu tun",
		ja = "作業はありません",
	},
	["refusal.unknown_car"] = {
		en = "This car is not in your garage",
		de = "Dieses Auto steht nicht in deiner Garage",
		ja = "この車はガレージにありません",
	},
	["refusal.unknown_part"] = {
		en = "This part is not available",
		de = "Dieses Teil ist nicht verfügbar",
		ja = "このパーツは取り扱いがありません",
	},
	["refusal.already_installed"] = { en = "Already installed", de = "Bereits eingebaut", ja = "装着済みです" },
	["refusal.not_installed"] = { en = "Not installed", de = "Nicht eingebaut", ja = "装着されていません" },
	["refusal.incompatible"] = {
		en = "Does not fit this car",
		de = "Passt nicht zu diesem Auto",
		ja = "この車には適合しません",
	},
	["refusal.slot_taken"] = {
		en = "Remove the other part first",
		de = "Zuerst das andere Teil ausbauen",
		ja = "先に別のパーツを取り外してください",
	},
	["refusal.missing_prerequisite"] = {
		en = "Another part is needed first",
		de = "Zuerst wird ein anderes Teil benötigt",
		ja = "先に別のパーツが必要です",
	},
	["refusal.conflict"] = {
		en = "Conflicts with an installed part",
		de = "Verträgt sich nicht mit einem eingebauten Teil",
		ja = "装着中のパーツと併用できません",
	},
	["refusal.setting_locked"] = {
		en = "No installed part allows this setting",
		de = "Kein eingebautes Teil erlaubt diese Einstellung",
		ja = "この調整ができるパーツがありません",
	},
	["refusal.setting_range"] = {
		en = "Value out of range",
		de = "Wert außerhalb des Bereichs",
		ja = "調整範囲を超えています",
	},
	["refusal.garage_full"] = {
		en = "No free garage space",
		de = "Kein freier Garagenplatz",
		ja = "ガレージに空きがありません",
	},
	["refusal.last_car"] = {
		en = "You cannot sell your last car",
		de = "Dein letztes Auto kannst du nicht verkaufen",
		ja = "最後の1台は売却できません",
	},
	["refusal.already_racing"] = {
		en = "Not during a race",
		de = "Nicht während eines Rennens",
		ja = "レース中はできません",
	},
	["refusal.stop_first"] = {
		en = "Stop the car first",
		de = "Zuerst anhalten",
		ja = "先に停車してください",
	},
	["refusal.can_pay"] = {
		en = "You can afford a proper repair",
		de = "Du kannst eine richtige Reparatur bezahlen",
		ja = "通常の修理を支払えます",
	},
	["refusal.event_pause"] = {
		en = "You did not start last time. Try again in a minute.",
		de = "Du bist zuletzt nicht losgefahren. Versuch es in einer Minute wieder.",
		ja = "前回スタートしませんでした。1分後にもう一度お試しください。",
	},
	["refusal.event_running"] = {
		en = "This race is running, try again soon",
		de = "Das Rennen läuft gerade, versuche es gleich noch einmal",
		ja = "レース進行中です。しばらくしてからお試しください",
	},
	["refusal.event_full"] = { en = "The grid is full", de = "Das Starterfeld ist voll", ja = "満員です" },
	["refusal.no_car"] = {
		en = "Your car is not ready",
		de = "Dein Auto ist nicht bereit",
		ja = "車の準備ができていません",
	},
	["refusal.measuring"] = {
		en = "Your car is still being measured",
		de = "Dein Auto wird noch vermessen",
		ja = "車両を計測中です",
	},
	["refusal.other"] = {
		en = "That did not work",
		de = "Das hat nicht geklappt",
		ja = "実行できませんでした",
	},
}

return table.freeze(Garage)
