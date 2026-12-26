--!strict
local Pool = require("../src/core/Pool")
local Rng = require("../src/core/Rng")
local SaveSchema = require("../src/core/SaveSchema")
local SpatialHash = require("../src/core/SpatialHash")
local T = require("./support/T")

-- Reference values were computed with an independent Python implementation of sfc32 / FNV-1a.
T.test("Rng matches the reference implementation", function()
	local rng = Rng.new(12345)
	for _, expected in { 3324841635, 3855780785, 1060919281, 3954940251 } do
		T.equal(rng:uint32(), expected)
	end
	local large = Rng.new(2 ^ 40 + 7)
	T.equal(large:uint32(), 251473621)
	T.equal(large:uint32(), 3987187133)
	local fork = Rng.new(12345):fork("traffic")
	for _, expected in { 3758609970, 2517114942, 3381332766 } do
		T.equal(fork:uint32(), expected)
	end
end)

T.test("Rng: serialised state continues the sequence and still forks identically", function()
	local rng = Rng.new(7)
	for _ = 1, 100 do
		rng:next()
	end
	local state = rng:serialize()
	local restored = Rng.deserialize(state)
	T.equal(restored:fork("x"):uint32(), rng:fork("x"):uint32())
	for _ = 1, 100 do
		T.equal(restored:next(), rng:next())
	end
	T.equal(Rng.deserialize(state):serialize()[1], state[1], "restoring must not modify the state")
	for _, bad in { {}, { 1, 2, 3, 4, 5, -1 }, { 1, 2, 3, 4, 5, 0.5 }, { 1, 2, 3, 4, 5, 2 ^ 32 } } do
		T.throws(function()
			Rng.deserialize(bad)
		end, "invalid Rng state")
	end
end)

T.test("Rng: fork does not depend on or influence draws of the parent", function()
	local a, b = Rng.new(99), Rng.new(99)
	a:next()
	local fromA, fromB = a:fork("police"), b:fork("police")
	T.equal(fromA:uint32(), fromB:uint32())
	b:next()
	T.equal(a:uint32(), b:uint32())
	T.truthy(a:fork("police"):uint32() ~= a:fork("traffic"):uint32())
end)

T.test("Rng: next is uniform (mean, variance, 20 bins chi-square)", function()
	local rng = Rng.new(2024)
	local n, sum, squares = 100000, 0, 0
	local bins = table.create(20, 0)
	for _ = 1, n do
		local x = rng:next()
		T.truthy(x >= 0 and x < 1)
		sum += x
		squares += x * x
		bins[math.floor(x * 20) + 1] += 1
	end
	T.near(sum / n, 0.5, 0.005) -- 5 sigma = 0.0046
	T.near(squares / n, 1 / 3, 0.005)
	local chi = 0
	for _, count in bins do
		chi += (count - n / 20) ^ 2 / (n / 20)
	end
	T.between(chi, 5, 45) -- 19 degrees of freedom
end)

T.test("Rng: int covers both ends evenly, range stays half open", function()
	local rng = Rng.new(5)
	local counts: { [number]: number } = {}
	for _ = 1, 60000 do
		local value = rng:int(-2, 3)
		counts[value] = (counts[value] or 0) + 1
	end
	local distinct = 0
	for value, count in counts do
		distinct += 1
		T.between(value, -2, 3)
		T.near(count, 10000, 500)
	end
	T.equal(distinct, 6)
	T.equal(rng:int(4, 4), 4)
	T.equal(rng:range(2, 2), 2)
	local tight = 1 + 2 ^ -52 -- only one representable value below the maximum
	for _ = 1, 1000 do
		T.equal(rng:range(1, tight), 1)
	end
	T.throws(function()
		rng:int(1.5, 3)
	end)
	T.throws(function()
		rng:int(3, 1)
	end)
end)

T.test("Rng: weighted follows the weights and never picks weight 0", function()
	local rng = Rng.new(11)
	local counts: { [string]: number } = { a = 0, b = 0, c = 0, d = 0 }
	for _ = 1, 40000 do
		counts[rng:weighted({ "a", "b", "c", "d" }, { 0, 1, 3, 0 })] += 1
	end
	T.equal(counts.a, 0)
	T.equal(counts.d, 0)
	T.near(counts.b, 10000, 500)
	for _, weights in { { 0, 0 }, { 1, -1 }, { 1, 0 / 0 }, { 1 } } do
		T.throws(function()
			rng:weighted({ "a", "b" }, weights)
		end)
	end
	T.throws(function()
		rng:pick({})
	end, "empty")
end)

T.test("Rng: shuffle keeps all elements and reaches all 6 orders of 3 evenly", function()
	local rng = Rng.new(3)
	local counts: { [string]: number } = {}
	for _ = 1, 12000 do
		local key = table.concat(rng:shuffle({ 1, 2, 3 }), "")
		counts[key] = (counts[key] or 0) + 1
	end
	for _, key in { "123", "132", "213", "231", "312", "321" } do
		T.near(counts[key] or 0, 2000, 250, key)
	end
end)

type Smoke = { id: number, alpha: number }
local now = 0

local function smokePool(maxSize: number): (Pool.Pool<Smoke>, { number })
	local id = 0
	local destroyed: { number } = {}
	now = 0
	return Pool.new({
		maxSize = maxSize,
		clock = function()
			return now
		end,
		create = function(): Smoke
			id += 1
			return { id = id, alpha = 0 }
		end,
		reset = function(smoke: Smoke)
			assert(smoke.alpha ~= -1, "cannot reset")
			smoke.alpha = 0
		end,
		destroy = function(smoke: Smoke)
			table.insert(destroyed, smoke.id)
		end,
	}),
		destroyed
end

T.test("Pool: reuses reset objects and never exceeds its size", function()
	local pool = smokePool(2)
	local a, b = pool:acquire() :: Smoke, pool:acquire() :: Smoke
	T.truthy(a ~= b)
	T.equal(pool:acquire(), nil)
	a.alpha = 0.7
	T.equal(pool:release(a), true)
	local again = pool:acquire() :: Smoke
	T.truthy(again == a)
	T.equal(again.alpha, 0)
	local stats = pool:stats()
	T.equal(stats.created, 2)
	T.equal(stats.exhausted, 1)
	T.equal(stats.peakInUse, 2)
end)

T.test("Pool: double release and foreign objects are refused", function()
	local pool = smokePool(3)
	local a = pool:acquire() :: Smoke
	pool:release(a)
	T.equal(pool:release(a), false)
	T.equal(pool:release({ id = 0, alpha = 0 }), false)
	T.truthy(pool:acquire() ~= pool:acquire(), "one object must not be handed out twice")
	T.equal(pool:stats().badReleases, 2)
	T.equal(pool:stats().inUse, 2)
end)

T.test("Pool: leaks lists objects held too long, oldest first", function()
	local pool = smokePool(5)
	local first = pool:acquire() :: Smoke
	now = 10
	local second = pool:acquire() :: Smoke
	local returned = pool:acquire() :: Smoke
	pool:release(returned)
	now = 25
	pool:acquire()
	local leaks = pool:leaks(5)
	T.equal(#leaks, 2)
	T.truthy(leaks[1].object == first and leaks[2].object == second)
	T.equal(leaks[1].age, 25)
end)

T.test("Pool: an object that cannot be reset is destroyed, not reused", function()
	local pool, destroyed = smokePool(1)
	local a = pool:acquire() :: Smoke
	a.alpha = -1
	T.throws(function()
		pool:release(a)
	end, "reset failed")
	T.equal(destroyed[1], a.id)
	local replacement = pool:acquire()
	T.truthy(replacement ~= nil and replacement ~= a, "the destroyed object must free its place")
end)

T.test("Pool: prewarm respects the limit, clearIdle leaves used objects alone", function()
	local pool, destroyed = smokePool(4)
	local a = pool:acquire() :: Smoke
	pool:prewarm(10)
	T.equal(pool:stats().idle, 3)
	pool:clearIdle()
	T.equal(#destroyed, 3)
	T.equal(table.find(destroyed, a.id), nil)
	T.equal(pool:stats().inUse, 1)
end)

T.test("SpatialHash agrees with brute force through random inserts, moves and removals", function()
	local rng = Rng.new(77)
	local grid = SpatialHash.new(10) :: SpatialHash.SpatialHash<number>
	type Item = { x: number, z: number, r: number }
	local truth: { [number]: Item } = {}
	local out: { number } = {}
	local found = 0
	for step = 1, 6000 do
		local id = rng:int(1, 300)
		local x, z = rng:range(-150, 150), rng:range(-150, 150)
		local item = truth[id]
		if not item then
			local r = if rng:next() < 0.5 then 0 else rng:range(0, 12)
			grid:insert(id, x, z, r)
			truth[id] = { x = x, z = z, r = r }
		elseif rng:next() < 0.3 then
			T.equal(grid:remove(id), true)
			truth[id] = nil
		else
			grid:move(id, x, z)
			item.x, item.z = x, z
		end
		if step % 10 == 0 then
			local qx, qz, qr = rng:range(-160, 160), rng:range(-160, 160), rng:range(0, 30)
			T.truthy(grid:queryRadius(qx, qz, qr, out) == out)
			local seen: { [number]: boolean } = {}
			for _, hit in out do
				T.truthy(not seen[hit], "duplicate result")
				seen[hit] = true
			end
			local expected = 0
			for other, t in truth do
				if math.sqrt((t.x - qx) ^ 2 + (t.z - qz) ^ 2) <= qr + t.r then
					expected += 1
					T.truthy(seen[other], "missing item")
				end
			end
			T.equal(#out, expected)
			found += expected
		end
	end
	T.truthy(found > 1000, "the test must actually find items")
	local alive = 0
	for _ in truth do
		alive += 1
	end
	T.equal(grid:count(), alive)
	T.equal(#grid:queryRadius(0, 0, math.huge), alive)
end)

T.test("SpatialHash: border counts, negative cells work, misuse throws", function()
	local grid = SpatialHash.new(5) :: SpatialHash.SpatialHash<string>
	for index = 1, 50 do
		grid:insert(`far{index}`, 1000 + index * 20, 1000) -- keeps the query on the cell path
	end
	grid:insert("car", -3, -4)
	T.equal(#grid:queryRadius(0, 0, 5), 1)
	T.equal(#grid:queryRadius(0, 0, 4.999), 0)
	grid:insert("truck", -20, 0, 8)
	T.equal(grid:queryRadius(-10, 0, 2)[1], "truck")
	T.throws(function()
		grid:insert("car", 0, 0)
	end, "already in")
	T.throws(function()
		grid:move("ghost", 0, 0)
	end, "not in the grid")
	T.throws(function()
		grid:move("car", 0 / 0, 0)
	end, "outside the grid")
	T.equal(#grid:queryRadius(-3, -4, 0), 1, "a rejected move must not change the item")
	T.equal(grid:remove("ghost"), false)
end)

local function profileSchema(): SaveSchema.SaveSchema
	return SaveSchema.new({
		{
			validate = function(data)
				return if type(data.cash) == "number" then nil else "cash missing"
			end,
		},
		{
			migrate = function(old)
				old.wallet = { yen = old.cash } -- edits its argument on purpose
				old.cash = nil
				return old
			end,
		},
		{
			migrate = function(old)
				return { yen = old.wallet.yen, cars = old.cars or {} }
			end,
			validate = function(data)
				return if data.yen >= 0 then nil else "negative balance"
			end,
		},
	})
end

T.test("SaveSchema: migrates step by step without touching the input", function()
	local stored = { version = 1, data = { cash = 500, cars = { "kaze", "raijin" } } }
	local result = profileSchema():load(stored)
	assert(result.ok, "load failed")
	T.equal(result.fromVersion, 1)
	T.equal(result.data.yen, 500)
	T.equal(result.data.cars[2], "raijin")
	T.equal(stored.version, 1)
	T.equal(stored.data.cash, 500)
	T.equal((stored.data :: any).wallet, nil)
	result.data.cars[1] = "changed"
	T.equal(stored.data.cars[1], "kaze", "result must not share tables with the input")
end)

T.test("SaveSchema: starts at the stored version and round-trips the current one", function()
	local schema = profileSchema()
	local middle = schema:load({ version = 2, data = { wallet = { yen = 8 } } })
	assert(middle.ok, "load failed")
	T.equal(middle.data.yen, 8)
	local envelope = schema:pack(middle.data)
	assert(envelope, "pack failed")
	T.equal(envelope.version, 3)
	local again = schema:load(envelope)
	T.truthy(again.ok and again.data.yen == 8 and again.data ~= envelope.data)
end)

T.test("SaveSchema: every kind of bad data gets its own code and no exception", function()
	local schema = profileSchema()
	local function code(stored: any): string
		local result = schema:load(stored)
		return if result.ok then "ok" else result.code
	end
	T.equal(code({ version = 4, data = {} }), "newer_version")
	T.equal(code(nil), "corrupt")
	T.equal(code("text"), "corrupt")
	T.equal(code({ version = 1 }), "corrupt")
	T.equal(code({ version = 0, data = {} }), "corrupt")
	T.equal(code({ version = 1.5, data = {} }), "corrupt")
	T.equal(code({ version = 0 / 0, data = {} }), "corrupt")
	T.equal(code({ version = 3, data = { yen = 0 / 0 } }), "corrupt")
	T.equal(code({ version = 1, data = { cash = "x" } }), "invalid")
	T.equal(code({ version = 3, data = {} }), "invalid")
	T.equal(code({ version = 2, data = {} }), "migration_failed")
	T.equal(code({ version = 1, data = { cash = -1 } }), "migration_failed")
end)

T.test("SaveSchema: pack refuses what a DataStore would lose or reject, naming the path", function()
	local schema = SaveSchema.new({ {} })
	local cyclic: { [string]: any } = {}
	cyclic.self = cyclic
	local cases: { any } = {
		{ { a = { b = math.huge } }, "data.a.b" },
		{ { a = print }, "function" },
		{ { a = { 1, 2, x = 3 } }, "mixed" },
		{ { a = { [1] = 1, [3] = 3 } }, "sparse" },
		{ { a = { [5] = 1 } }, "not a string" },
		{ cyclic, "cyclic" },
	}
	for _, case in cases do
		local envelope, problem = schema:pack(case[1])
		T.equal(envelope, nil)
		T.truthy(string.find(tostring(problem), case[2], 1, true), tostring(problem))
	end
	local shared = { 1 }
	T.truthy(schema:pack({ a = shared, b = shared }), "shared tables are not cycles")
end)

T.test("SaveSchema: a missing migration step is found at construction", function()
	T.throws(function()
		SaveSchema.new({ {}, {} })
	end, "version 2 needs a migrate")
end)

T.test("Rng: weighted falls back to the last positive weight when rounding leaves a remainder", function()
	local rng = Rng.new(1)
	local forced = rng :: any
	forced.next = function()
		return 1 - 2 ^ -53
	end
	T.equal(rng:weighted({ 1, 2, 3, 4, 5, 6, 7, 8 }, { 8.4, 4.9, 2.7, 5, 7.5, 2.1, 9.8, 0 }), 7)
end)

T.test("Pool: destroy errors are counted and every idle object is still destroyed", function()
	local calls = 0
	local pool = Pool.new({
		maxSize = 5,
		create = function()
			return {}
		end,
		destroy = function()
			calls += 1
			assert(calls ~= 2, "destroy broke")
		end,
	})
	pool:prewarm(5)
	pool:clearIdle()
	T.equal(calls, 5)
	T.equal(pool:stats().destroyFailures, 1)
	T.equal(pool:stats().idle, 0)
end)

T.test("Pool: acquire inside reset cannot exceed maxSize", function()
	local created = 0
	local pool: Pool.Pool<{}>
	local inner: any = "unset"
	pool = Pool.new({
		maxSize = 1,
		create = function(): {}
			created += 1
			return {}
		end,
		reset = function()
			inner = pool:acquire()
		end,
	})
	pool:release(pool:acquire() :: {})
	T.equal(inner, nil)
	T.equal(created, 1)
	T.equal(pool:stats().inUse, 0)
	T.equal(pool:stats().idle, 1)
end)

T.test("SpatialHash: a rejected item leaves nothing behind", function()
	local grid = SpatialHash.new(10) :: SpatialHash.SpatialHash<any>
	for _, item in { false, 0 / 0 } :: { any } do
		T.throws(function()
			grid:insert(if item == false then nil else item, 0, 0)
		end, "item must not be")
	end
	T.equal(grid:count(), 0)
	T.equal(#grid:queryRadius(0, 0, 1), 0)
	grid:insert("a", 0, 0)
	T.equal(#grid:queryRadius(0, 0, 1), 1)
end)

T.test("SpatialHash: removing the largest items restores the narrow search", function()
	local grid = SpatialHash.new(10) :: SpatialHash.SpatialHash<number>
	for index = 1, 100 do
		grid:insert(index, index * 100, 0, 2)
	end
	local maxRadius = function(): number
		return (grid :: any)._maxRadius
	end
	grid:insert(1000, 0, 0, 500)
	grid:insert(1001, 0, 0, 500)
	grid:remove(1000)
	T.equal(maxRadius(), 500)
	T.equal(#grid:queryRadius(-500, 0, 0), 1)
	grid:remove(1001)
	T.equal(maxRadius(), 2)
	T.equal(#grid:queryRadius(103, 0, 1), 1)
	for index = 1, 100 do
		grid:remove(index)
	end
	T.equal(maxRadius(), 0)
	grid:insert(1, 0, 0, 3)
	T.equal(#grid:queryRadius(4, 0, 1), 1)
end)

T.test("SaveSchema: NaN produced by a migration is refused, not handed to the game", function()
	local schema = SaveSchema.new({
		{},
		{
			migrate = function(old)
				return { rate = old.cash / old.races }
			end,
		},
	})
	local result = schema:load({ version = 1, data = { cash = 0, races = 0 } })
	assert(not result.ok, "NaN was accepted")
	T.equal(result.code, "migration_failed")
	T.truthy((string.find(result.message, "data.rate", 1, true)))
	T.equal(schema:load({ version = 1, data = { cash = 4, races = 2 } }).ok, true)
end)

T.test("SaveSchema: strings and keys must be UTF-8", function()
	local schema = SaveSchema.new({ {} })
	T.equal(schema:pack({ name = "\255\254" }), nil)
	T.equal(schema:pack({ ["\255"] = 1 }), nil)
	T.truthy(schema:pack({ name = "赤線 é" }))
end)

-- Last on purpose: without the fix this call never returns.
T.test("SpatialHash: far away and infinite queries return", function()
	local grid = SpatialHash.new(10) :: SpatialHash.SpatialHash<number>
	for index = 1, 100 do
		grid:insert(index, index, 0)
	end
	for _, far in { 1e10, -1e18, 1e300 } do
		T.equal(#grid:queryRadius(far, 0, 1), 0)
		T.equal(#grid:queryRadius(0, far, 1), 0)
	end
	T.equal(#grid:queryRadius(0, 0, math.huge), 100)
	for _, bad in { math.huge, -math.huge, 0 / 0 } do
		T.throws(function()
			grid:queryRadius(bad, 0, 1)
		end, "invalid query")
		T.throws(function()
			grid:queryRadius(0, bad, 1)
		end, "invalid query")
	end
end)

T.finish()
