--!strict
-- What the control room says to a driver. Calm and factual; amounts are added by the client.
local Police: { [string]: { [string]: string } } = {
	["police.stop_request"] = {
		en = "Police: please pull over and stop",
		de = "Polizei: Bitte links heranfahren und anhalten",
		ja = "警察です。左に寄せて停車してください",
	},
	["police.lost"] = {
		en = "The police have lost sight of you and are searching",
		de = "Die Polizei hat dich aus den Augen verloren und sucht",
		ja = "警察があなたを見失い、捜索中です",
	},
	["police.found"] = {
		en = "The police have seen you again",
		de = "Die Polizei hat dich wieder gesehen",
		ja = "警察に再び発見されました",
	},
	["police.level.2"] = {
		en = "Police: you did not stop, a second car is on its way",
		de = "Polizei: Du hast nicht angehalten, ein zweiter Wagen kommt",
		ja = "停止しなかったため、応援の車両が向かっています",
	},
	["police.level.3"] = {
		en = "Police: more cars are on their way",
		de = "Polizei: Weitere Wagen kommen",
		ja = "警察です。さらに車両が向かっています",
	},
	["police.level.4"] = {
		en = "Police: roadblocks are possible, one side stays open",
		de = "Polizei: Sperren sind möglich, eine Seite bleibt frei",
		ja = "検問の可能性があります。片側は通行できます",
	},
	["police.reason.speeding"] = {
		en = "Reason: too fast",
		de = "Grund: zu schnell",
		ja = "理由：速度超過",
	},
	["police.reason.red_light"] = {
		en = "Reason: red light",
		de = "Grund: rote Ampel",
		ja = "理由：信号無視",
	},
	["police.reason.collision"] = {
		en = "Reason: you hit another car",
		de = "Grund: Du hast ein anderes Auto gerammt",
		ja = "理由：他の車との衝突",
	},
	["police.reason.dangerous"] = {
		en = "Reason: dangerous driving",
		de = "Grund: gefährliche Fahrweise",
		ja = "理由：危険運転",
	},
	["police.reason.check"] = {
		en = "Reason: your car looks like one we are searching for",
		de = "Grund: Dein Auto sieht aus wie ein gesuchtes",
		ja = "理由：捜索中の車と似ているため",
	},
	["police.outcome.moved"] = {
		en = "The game moved your car during a pursuit. The fine came by mail",
		de = "Das Spiel hat dein Auto während der Verfolgung versetzt. Das Bußgeld kam per Post",
		ja = "追跡中に車両が移動されました。罰金の通知が届きました",
	},
	["police.outcome.unpaid"] = {
		en = "Police case closed. Nothing to pay",
		de = "Polizeifall beendet. Du musst nichts zahlen",
		ja = "警察の対応は終了しました。支払いはありません",
	},
	["police.outcome.complied"] = {
		en = "Thank you for stopping. Small fine",
		de = "Danke fürs Anhalten. Kleines Bußgeld",
		ja = "ご協力ありがとうございます。少額の反則金",
	},
	["police.outcome.stopped"] = {
		en = "Stopped by the police. Fine",
		de = "Von der Polizei angehalten. Bußgeld",
		ja = "警察に停止させられました。罰金",
	},
	["police.outcome.recorded"] = {
		en = "Pursuit ended. The fine came by mail",
		de = "Verfolgung beendet. Das Bußgeld kam per Post",
		ja = "追跡は終了しました。罰金の通知が届きました",
	},
	["police.outcome.released"] = {
		en = "Police: you may drive on",
		de = "Polizei: Du darfst weiterfahren",
		ja = "どうぞお進みください",
	},
	["police.outcome.escaped"] = {
		en = "The police have ended the search",
		de = "Die Polizei hat die Suche beendet",
		ja = "警察は捜索を終了しました",
	},
	["police.outcome.escaped_known"] = {
		en = "Search ended. Your plate was read, a small fine came by mail",
		de = "Suche beendet. Dein Kennzeichen war bekannt, kleines Bußgeld per Post",
		ja = "捜索は終了しました。ナンバーが確認され、少額の反則金が届きました",
	},
	["police.outcome.abandoned"] = {
		en = "You left the police check. Fine",
		de = "Du hast die Polizeikontrolle verlassen. Bußgeld",
		ja = "検問から離れました。罰金",
	},
	["police.outcome.excused"] = {
		en = "The game moved your car. Police case closed, small fine",
		de = "Das Spiel hat dein Auto versetzt. Fall beendet, kleines Bußgeld",
		ja = "車両が移動されたため終了しました。少額の反則金",
	},
}

return Police
