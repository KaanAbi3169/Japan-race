--!strict
local Catalog = require("../src/vehicles/Catalog")
local SetupCodec = require("../src/vehicles/SetupCodec")
local T = require("./support/T")
local Tuning = require("../src/vehicles/Tuning")

T.test("a set-up survives the way through the text", function()
	for _, setup in
		{
			{ parts = {}, settings = {} },
			{ parts = { "ecu1", "clutch_sport" }, settings = {} },
			{ parts = { "coilover_sport" }, settings = { springFront = 1 / 3, brakeBias = -0.05 } },
		} :: { Tuning.Setup }
	do
		local text = SetupCodec.encode(setup)
		local back = assert(SetupCodec.decode(text))
		T.equal(table.concat(back.parts, "|"), table.concat(setup.parts, "|"))
		for key, value in setup.settings :: { [string]: number } do
			T.equal((back.settings :: any)[key], value, key)
		end
		T.equal(SetupCodec.encode(back), text)
	end
	T.equal(SetupCodec.encode({ parts = {} }), "")
end)

T.test("malformed texts are refused, unknown parts are left to Tuning", function()
	for _, text in { ";x", "a;b=", "a;b=c", "a;b=1;c", string.rep("a", 5000) } do
		T.equal(SetupCodec.decode(text), nil, string.sub(text, 1, 10))
	end
	local spec = assert(Catalog.get("tsurugane_setsuna_rs")).spec
	T.equal(Tuning.apply(spec, assert(SetupCodec.decode("nothing"))).ok, false)
	T.equal(Tuning.apply(spec, assert(SetupCodec.decode(","))).ok, false)
	T.truthy(Tuning.apply(spec, assert(SetupCodec.decode(""))).ok)
end)

T.finish()
