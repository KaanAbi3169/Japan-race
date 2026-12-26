--!strict
--[[
	Finite state machine driven by a declarative transition table.
	Order of a transition: guard, exit(old), current = new, enter(new).
	Guards, exit and enter cannot start another transition; return a state name from `tick` to move on.
	A `tick` that returns a state without a listed transition throws; a guard may reject it silently.
	Errors in handlers reach the caller: after a failed exit the old state stays, after a failed enter the new one.
]]
local StateMachine = {}

export type State<C> = {
	enter: ((context: C, from: string?) -> ())?,
	exit: ((context: C, to: string) -> ())?,
	tick: ((context: C, dt: number) -> string?)?, -- may return the next state
}
export type Definition<C> = {
	initial: string,
	states: { [string]: State<C> },
	-- transitions[from][to] = true, or a guard that must return true
	transitions: { [string]: { [string]: boolean | ((context: C) -> boolean) } },
}
export type StateMachine<C> = {
	current: string,
	timeInState: number, -- seconds, advanced by tick
	can: (self: StateMachine<C>, to: string) -> (boolean, string?),
	go: (self: StateMachine<C>, to: string) -> (boolean, string?), -- false + reason when rejected
	tick: (self: StateMachine<C>, dt: number) -> (),
}
type Self = {
	current: string,
	timeInState: number,
	_definition: Definition<any>,
	_context: any,
	_busy: boolean,
}

local methods = {}
local metatable = { __index = methods }

function methods.can(self: Self, to: string): (boolean, string?)
	if not self._definition.states[to] then
		error(`unknown state "{to}"`, 2)
	end
	if self._busy then
		return false, `cannot go to "{to}" during another transition`
	end
	local targets = self._definition.transitions[self.current]
	local rule = targets and targets[to]
	if not rule then
		return false, `no transition "{self.current}" -> "{to}"`
	end
	local allowed = rule == true
	if type(rule) == "function" then
		self._busy = true -- a guard that calls go() must not move the machine underneath this check
		local ok, result = pcall(rule, self._context)
		self._busy = false
		if not ok then
			error(result, 0)
		end
		allowed = result == true
	end
	if not allowed then
		return false, `guard rejected "{self.current}" -> "{to}"`
	end
	return true, nil
end

function methods.go(self: Self, to: string): (boolean, string?)
	local allowed, reason = methods.can(self, to)
	if not allowed then
		return false, reason
	end
	local from = self.current
	local states = self._definition.states
	self._busy = true
	local ok, err = pcall(function()
		local exit, enter = states[from].exit, states[to].enter
		if exit then
			exit(self._context, to)
		end
		self.current = to
		self.timeInState = 0
		if enter then
			enter(self._context, from)
		end
	end)
	self._busy = false
	if not ok then
		error(err, 0)
	end
	return true, nil
end

function methods.tick(self: Self, dt: number)
	self.timeInState += dt
	local tick = self._definition.states[self.current].tick
	local nextState = tick and tick(self._context, dt)
	if nextState then
		local targets = self._definition.transitions[self.current]
		if self._definition.states[nextState] and not (targets and targets[nextState]) then
			error(`tick requested "{nextState}", but there is no transition "{self.current}" -> "{nextState}"`, 0)
		end
		methods.go(self, nextState)
	end
end

-- Validates the whole table and enters the initial state.
function StateMachine.new<C>(definition: Definition<C>, context: C): StateMachine<C>
	local states = definition.states
	assert(states[definition.initial], `unknown initial state "{definition.initial}"`)
	for from, targets in definition.transitions do
		assert(states[from], `transition from unknown state "{from}"`)
		for to in targets do
			assert(states[to], `transition "{from}" -> unknown state "{to}"`)
		end
	end
	local self: Self = {
		current = definition.initial,
		timeInState = 0,
		_definition = definition :: any,
		_context = context,
		_busy = true,
	}
	local machine = setmetatable(self, metatable)
	local enter = states[definition.initial].enter
	if enter then
		enter(context, nil)
	end
	self._busy = false
	return machine :: any
end

return StateMachine
