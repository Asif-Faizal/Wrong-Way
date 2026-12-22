class_name Solver
extends RefCounted
## Breadth-first search over the real Sim rules, used by tests to prove that a
## level can be finished and that its par is the true minimum number of moves.

const WAIT_TICKS := Sim.MOVE_TICKS


## Returns {solved, moves, actions}. Actions are directions; ZERO means wait.
static func solve(level: LevelData) -> Dictionary:
	var cycle := 1
	for w in level.walls:
		cycle = _lcm(cycle, w["beat_ticks"] * w["path"].size())
	# 0-1 search: a move costs 1 and a wait costs 0, so waits go to the front.
	var frontier: Array = [{"p": level.start, "r": false, "t": 0, "m": 0, "a": []}]
	var best := {}
	while not frontier.is_empty():
		var n: Dictionary = frontier.pop_front()
		var key := [n.p, n.r, n.t]
		if best.get(key, 1 << 30) <= n.m:
			continue
		best[key] = n.m
		if n.p == level.exit:
			return {"solved": true, "moves": n.m, "actions": n.a}
		if not level.walls.is_empty():
			var waited := _step(level, n, Vector2i.ZERO, cycle)
			if not waited.is_empty():
				frontier.push_front(waited)
		for dir in Rules.DIRS.values():
			var moved := _step(level, n, dir, cycle)
			if not moved.is_empty():
				frontier.push_back(moved)
	return {"solved": false, "moves": -1, "actions": []}


## Runs the real Sim for one move or one wait. Returns {} if it fails or bonks.
static func _step(level: LevelData, n: Dictionary, asked: Vector2i, cycle: int) -> Dictionary:
	var sim := Sim.new(level)
	sim.start()
	sim.tick_count = n.t
	sim.pos = n.p
	sim.rules.reversed = n.r
	for i in level.walls.size():
		var w := level.walls[i]
		sim.wall_steps[i] = (int(w["start"]) + int(n.t) / int(w["beat_ticks"])) % w["path"].size()
	if asked != Vector2i.ZERO:
		sim.request_move(asked)
	for i in WAIT_TICKS:
		sim.tick()
	if sim.state == Sim.State.FAILED or (asked != Vector2i.ZERO and sim.moves == 0):
		return {}
	var t := (int(n.t) + WAIT_TICKS) % cycle if not level.walls.is_empty() else 0
	return {"p": sim.pos, "r": sim.rules.reversed, "t": t, "m": n.m + sim.moves, "a": n.a + [asked]}


static func _lcm(a: int, b: int) -> int:
	var x := a
	var y := b
	while y != 0:
		var r := x % y
		x = y
		y = r
	return a / x * b
