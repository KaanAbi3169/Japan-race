--!strict
--[[
	Deterministic random numbers (sfc32: 128 bit state, 32 bit output, no multiplication needed).
	Same seed, same sequence on every platform. Not cryptographically secure.
]]
local Rng = {}
Rng.__index = Rng

export type State = { number } -- six uint32: a, b, c, counter, seedLow, seedHigh
type Fields = { _a: number, _b: number, _c: number, _counter: number, _seedLow: number, _seedHigh: number }
export type Rng = typeof(setmetatable({} :: Fields, Rng))

local TWO32 = 4294967296
local ROOT_STREAM = 0x9E3779B9
local WARM_UP = 15

local function nextUint32(self: Fields): number
	local a, b, c, counter = self._a, self._b, self._c, self._counter
	local result = (a + b + counter) % TWO32
	self._counter = (counter + 1) % TWO32
	self._a = bit32.bxor(b, bit32.rshift(b, 9))
	self._b = (c + bit32.lshift(c, 3)) % TWO32
	self._c = (bit32.lrotate(c, 21) + result) % TWO32
	return result
end

local function create(seedLow: number, seedHigh: number, stream: number): Rng
	local self: Fields =
		{ _a = seedLow, _b = seedHigh, _c = stream, _counter = 1, _seedLow = seedLow, _seedHigh = seedHigh }
	for _ = 1, WARM_UP do
		nextUint32(self)
	end
	return setmetatable(self, Rng)
end

-- 32 bit FNV-1a; the product is split so that it stays exact in a double.
local function hash(text: string): number
	local h = 0x811C9DC5
	for index = 1, #text do
		h = bit32.bxor(h, string.byte(text, index))
		h = (bit32.lshift(h, 24) + h * 0x193) % TWO32
	end
	return h
end

-- `seed`: integer from 0 to 2^53 - 1.
function Rng.new(seed: number): Rng
	assert(seed >= 0 and seed < 2 ^ 53 and seed % 1 == 0, "seed must be an integer in 0..2^53-1")
	return create(seed % TWO32, seed // TWO32, ROOT_STREAM)
end

-- Independent stream that depends only on this generator's seed and the label, not on how much was drawn.
-- The same label always gives the same stream.
function Rng.fork(self: Rng, label: string): Rng
	local mixer = create(self._seedLow, self._seedHigh, hash(label))
	return create(nextUint32(mixer), nextUint32(mixer), ROOT_STREAM)
end

function Rng.uint32(self: Rng): number
	return nextUint32(self)
end

-- [0, 1) with 53 random bits.
function Rng.next(self: Rng): number
	local high = bit32.rshift(nextUint32(self), 5)
	local low = bit32.rshift(nextUint32(self), 6)
	return (high * 67108864 + low) / 9007199254740992
end

-- Float in [min, max); min when both are equal.
function Rng.range(self: Rng, min: number, max: number): number
	assert(min <= max and max - min < math.huge, "range needs finite min <= max")
	local value = min + (max - min) * self:next()
	return if value < max then value else min -- rounding may reach max
end

-- Integer in [min, max], both included.
function Rng.int(self: Rng, min: number, max: number): number
	assert(min % 1 == 0 and max % 1 == 0 and min <= max, "int needs integers min <= max")
	assert(max - min < TWO32, "int supports at most 2^32 values")
	return min + math.floor(self:next() * (max - min + 1))
end

function Rng.pick<T>(self: Rng, list: { T }): T
	assert(#list > 0, "cannot pick from an empty list")
	return list[self:int(1, #list)]
end

-- Picks items[i] with probability weights[i] / sum. Weight 0 is never picked.
function Rng.weighted<T>(self: Rng, items: { T }, weights: { number }): T
	assert(#items == #weights, "items and weights differ in length")
	local total = 0
	for _, weight in weights do
		assert(weight >= 0 and weight < math.huge, "weights must be finite and not negative")
		total += weight
	end
	assert(total > 0 and total < math.huge, "weights need a positive finite sum")
	local remaining = self:next() * total
	local chosen = 0
	for index, weight in weights do
		if weight > 0 then
			chosen = index -- also the fallback if rounding leaves a remainder
			remaining -= weight
			if remaining < 0 then
				break
			end
		end
	end
	return items[chosen]
end

-- Fisher-Yates, in place. Returns the same table.
function Rng.shuffle<T>(self: Rng, list: { T }): { T }
	for index = #list, 2, -1 do
		local other = self:int(1, index)
		list[index], list[other] = list[other], list[index]
	end
	return list
end

-- Plain array, storable as JSON.
function Rng.serialize(self: Rng): State
	return { self._a, self._b, self._c, self._counter, self._seedLow, self._seedHigh }
end

function Rng.deserialize(state: State): Rng
	assert(type(state) == "table" and #state == 6, "invalid Rng state")
	for _, word in state do
		assert(type(word) == "number" and word >= 0 and word < TWO32 and word % 1 == 0, "invalid Rng state")
	end
	local self: Fields = {
		_a = state[1],
		_b = state[2],
		_c = state[3],
		_counter = state[4],
		_seedLow = state[5],
		_seedHigh = state[6],
	}
	return setmetatable(self, Rng)
end

return Rng
