class_name Solver
extends RefCounted
## Breadth-first search over the real Sim rules, used by tests to prove that a
## level can be finished and that its par is the true minimum number of moves.
##
## Lag only shifts when a swipe lands, so the search works with landing times
## and starts one delay in, when the first swipe can land.

const WAIT_TICKS := Sim.MOVE_TICKS


## Returns {solved, moves, actions}. Actions are swipes, one every WAIT_TICKS;
## ZERO means wait.
static func solve(level: LevelData) -> Dictionary:
	var cycle := 1
	for w in level.walls:
		cycle = _lcm(cycle, w.beat_ticks * w.path.size())
	for p in level.passages:
		cycle = _lcm(cycle, p.every_ticks)
	if level.turn_ticks > 0:
		cycle = _lcm(cycle, level.turn_ticks * 4)
	var lag := level.delay_ticks
	level.delay_ticks = 0
	var result := _search(level, cycle, lag)
	level.delay_ticks = lag
	return result


static func _search(level: LevelData, cycle: int, first_tick: int) -> Dictionary:
	var timed := cycle > 1
	# 0-1 search: a move costs 1 and a wait costs 0, so waits go to the front.
	var frontier: Array = [{"p": level.start, "r": false, "s": {}, "t": first_tick if timed else 0, "m": 0, "up": null, "a": Vector2i.ZERO}]
	var best := {}
	while not frontier.is_empty():
		var n: Dictionary = frontier.pop_front()
		var key := [n.p, n.r, n.s.keys(), n.t]
		if best.get(key, 1 << 30) <= n.m:
			continue
		best[key] = n.m
		if n.p == level.exit:
			return {"solved": true, "moves": n.m, "actions": _trace(n)}
		if timed:
			var waited := _step(level, n, Vector2i.ZERO, cycle)
			if not waited.is_empty():
				frontier.push_front(waited)
		for dir in Rules.DIRS.values():
			var moved := _step(level, n, dir, cycle)
			if not moved.is_empty():
				frontier.push_back(moved)
	return {"solved": false, "moves": -1, "actions": []}


static func _trace(n: Dictionary) -> Array:
	var actions := []
	while n.up != null:
		actions.push_front(n.a)
		n = n.up
	return actions


## Runs the real Sim for one move or one wait. Returns {} if it fails or bonks.
static func _step(level: LevelData, n: Dictionary, asked: Vector2i, cycle: int) -> Dictionary:
	var sim := Sim.new(level)
	sim.start()
	sim.seek(n.t)
	sim.pos = n.p
	sim.rules.reversed = n.r
	sim.pressed = n.s.duplicate()
	if asked != Vector2i.ZERO:
		sim.request_move(asked)
	for i in WAIT_TICKS:
		sim.tick()
	if sim.state == Sim.State.FAILED or (asked != Vector2i.ZERO and sim.moves == 0):
		return {}
	var t := (int(n.t) + WAIT_TICKS) % cycle if cycle > 1 else 0
	var s := {}
	for cell in level.switches:  # fixed order, so equal sets compare equal
		if sim.pressed.has(cell):
			s[cell] = true
	return {"p": sim.pos, "r": sim.rules.reversed, "s": s, "t": t, "m": n.m + sim.moves, "up": n, "a": asked}


static func _lcm(a: int, b: int) -> int:
	var x := a
	var y := b
	while y != 0:
		var r := x % y
		x = y
		y = r
	@warning_ignore("integer_division")
	return a / x * b
