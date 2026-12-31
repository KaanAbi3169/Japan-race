--!strict
-- Token bucket: `rate` tokens per second, at most `burst` saved up. The caller supplies the clock.
local RateLimiter = {}

export type Limiter = { rate: number, burst: number, tokens: number, last: number, rejected: number }

function RateLimiter.new(rate: number, burst: number, now: number): Limiter
	return { rate = rate, burst = burst, tokens = burst, last = now, rejected = 0 }
end

function RateLimiter.allow(limiter: Limiter, now: number): boolean
	local elapsed = math.max(0, now - limiter.last)
	limiter.last = now
	limiter.tokens = math.min(limiter.burst, limiter.tokens + elapsed * limiter.rate)
	if limiter.tokens >= 1 then
		limiter.tokens -= 1
		return true
	end
	limiter.rejected += 1
	return false
end

return table.freeze(RateLimiter)
