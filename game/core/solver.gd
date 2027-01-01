class_name Solver
extends RefCounted
## Breadth-first search over the real Sim rules, used by tests to prove that a
## level can be finished and that its par is the true minimum number of moves.
##
## Lag only shifts when a swipe lands, so the search works with landing times
## and starts one delay in, when the first swipe can land.

const WAIT_TICKS := Sim.MOVE_TICKS
## Three swipes a second. A level that needs more than this is a reflex test.
const HUMAN_TICKS := 20
## A person also reacts late and keeps clear of a beam that is about to fire.
## The solver has perfect timing, so beam levels are walked again at this pace
## with every beam this much longer at both ends.
const CALM_TICKS := 24
const BEAM_MARGIN := 12


## Returns {solved, moves, actions, seconds}. Actions are swipes, one every
## `pace` ticks; ZERO means wait.
static func solve(level: LevelData, pace := WAIT_TICKS) -> Dictionary:
	return _run(level, pace, false)


## Walks everything a player can reach at a human pace. Returns {seconds, traps,
## states}: the quickest finish (-1 if there is none), and the states from which
## the level can neither be finished nor failed, so they would have to find the
## pause button.
static func explore(level: LevelData, pace := HUMAN_TICKS) -> Dictionary:
	return _run(level, pace, true)


## The quickest finish at this pace, in seconds, for someone who stays out of a
## beam for `margin` ticks before and after it is on. -1 if there is none.
static func seconds_with_care(level: LevelData, pace := CALM_TICKS, margin := BEAM_MARGIN) -> float:
	var beams := _widen_beams(level, margin)
	var seconds: float = explore(level, pace).seconds
	level.beams = beams
	return seconds


## Makes every beam longer at both ends. Returns the beams as they were.
static func _widen_beams(level: LevelData, margin := BEAM_MARGIN) -> Array[Dictionary]:
	var beams := level.beams.duplicate(true)
	for b in level.beams:
		b.on_ticks += 2 * margin
		b.offset_ticks = posmod(b.offset_ticks - margin, b.every_ticks)
	return beams


## The way through for a hint: every cell to go to, in order, for someone who
## plays at a human pace. A slide counts as the cell it ends on, a door as the
## door you walk into. Empty if there is no such way.
static func route(level: LevelData) -> Array[Vector2i]:
	var pace := HUMAN_TICKS if level.beams.is_empty() else CALM_TICKS
	var beams := _widen_beams(level)
	var solution := solve(level, pace)
	level.beams = beams
	var cells: Array[Vector2i] = []
	if not solution.solved:
		return cells
	var sim := Sim.new(level)
	sim.start()
	for a in solution.actions:
		if a != Vector2i.ZERO:
			sim.request_move(a)
		for i in pace:
			sim.tick()
	for i in level.delay_ticks:
		sim.tick()
	for e in sim.events:
		if e.type == "moved":
			cells.append(e.to)
	return cells if sim.state == Sim.State.COMPLETED else ([] as Array[Vector2i])


## Whether going to exactly these cells, waiting wherever that helps, finishes
## the level at a human pace. Far quicker than solving it.
static func follows(level: LevelData, cells: Array[Vector2i]) -> bool:
	var pace := HUMAN_TICKS if level.beams.is_empty() else CALM_TICKS
	var beams := _widen_beams(level)
	var lag := level.delay_ticks
	level.delay_ticks = 0
	var cycle := _cycle(level)
	var here := [_first(level, cycle, lag)]
	var won := false
	for i in cells.size():
		var target: Vector2i = level.doors.get(cells[i], cells[i])
		var seen := {}
		var next := {}
		while not here.is_empty():
			var n: Dictionary = here.pop_back()
			var key := _key(n)
			if seen.has(key):
				continue
			seen[key] = true
			if cycle > 1:
				var waited := _step(level, n, Vector2i.ZERO, cycle, pace)
				if not waited.is_empty() and not waited.failed:
					here.append(waited)
			for dir in Rules.DIRS.values():
				var moved := _step(level, n, dir, cycle, pace)
				if not moved.is_empty() and not moved.failed and moved.p == target:
					next[_key(moved)] = moved
					won = moved.done
		here = next.values()
		if here.is_empty():
			won = false
			break
	level.delay_ticks = lag
	level.beams = beams
	return won


## Ticks after which everything timed is back where it started.
static func _cycle(level: LevelData) -> int:
	var cycle := 1
	for w in level.walls:
		cycle = _lcm(cycle, w.beat_ticks * w.path.size())
	for p in level.passages:
		cycle = _lcm(cycle, p.every_ticks)
	for b in level.beams:
		cycle = _lcm(cycle, b.every_ticks)
	if level.turn_ticks > 0:
		cycle = _lcm(cycle, level.turn_ticks * 4)
	return cycle


static func _run(level: LevelData, pace: int, everything: bool) -> Dictionary:
	var cycle := _cycle(level)
	var lag := level.delay_ticks
	level.delay_ticks = 0
	var result := _explore(level, cycle, lag, pace) if everything else _search(level, cycle, lag, pace)
	level.delay_ticks = lag
	return result


static func _first(level: LevelData, cycle: int, first_tick: int) -> Dictionary:
	return {"p": level.start, "r": false, "s": {}, "x": level.exit, "c": {}, "f": {}, "st": [level.start] as Array[Vector2i], "ck": "", "tw": level.twin_start, "ph": 0, "t": maxi(0, first_tick - 1) if cycle > 1 else 0,
		"m": 0, "up": null, "a": Vector2i.ZERO, "done": false, "failed": false}


static func _key(n: Dictionary) -> Array:
	return [n.p, n.r, n.s.keys(), n.ck, n.st, n.t, n.tw, n.ph]


static func _search(level: LevelData, cycle: int, first_tick: int, pace: int) -> Dictionary:
	# Fewest moves first, then least time. Each list below is in order of time.
	var first := _first(level, cycle, first_tick)
	first["n"] = 0
	var moves: Array = [first]
	var waits: Array = []
	var later: Array = []
	var mi := 0
	var wi := 0
	var best := {}
	while true:
		if mi >= moves.size() and wi >= waits.size():
			if later.is_empty():
				break
			moves = later
			waits = []
			later = []
			mi = 0
			wi = 0
		var n: Dictionary
		if wi >= waits.size() or (mi < moves.size() and moves[mi].n <= waits[wi].n):
			n = moves[mi]
			mi += 1
		else:
			n = waits[wi]
			wi += 1
		var key := _key(n)
		if best.has(key):
			continue
		best[key] = true
		if n.done:
			return {"solved": true, "moves": n.m, "actions": _trace(n)}
		if cycle > 1:
			var waited := _step(level, n, Vector2i.ZERO, cycle, pace)
			if not waited.is_empty() and not waited.failed:
				waited["n"] = n.n + 1
				waits.push_back(waited)
		for dir in Rules.DIRS.values():
			var moved := _step(level, n, dir, cycle, pace)
			if not moved.is_empty() and not moved.failed:
				moved["n"] = n.n + 1
				later.push_back(moved)
	return {"solved": false, "moves": -1, "actions": []}


## Walks every reachable state, then works back from the ends.
static func _explore(level: LevelData, cycle: int, first_tick: int, pace: int) -> Dictionary:
	var first := _first(level, cycle, first_tick)
	var known := {_key(first): true}
	var into := {}
	var alive := []
	var todo := [first]
	var next_up := 0
	var quickest := -1
	first["n"] = 0
	while next_up < todo.size():
		var n: Dictionary = todo[next_up]
		next_up += 1
		var key := _key(n)
		var ends := false
		for dir in [Vector2i.ZERO] + Rules.DIRS.values():
			if dir == Vector2i.ZERO and cycle == 1:
				continue
			var next := _step(level, n, dir, cycle, pace)
			if next.is_empty():
				continue
			if next.done or next.failed:
				ends = true
				if next.done and quickest < 0:
					quickest = n.n + 1
				continue
			var k := _key(next)
			into.get_or_add(k, []).append(key)
			if not known.has(k):
				next["n"] = n.n + 1
				next.up = null
				known[k] = true
				todo.append(next)
		if ends:
			alive.append(key)
	var fine := {}
	while not alive.is_empty():
		var key: Array = alive.pop_back()
		if not fine.has(key):
			fine[key] = true
			alive.append_array(into.get(key, []))
	return {"seconds": quickest * pace / 60.0 if quickest >= 0 else -1.0, "traps": known.keys().filter(func(k: Array) -> bool: return not fine.has(k)), "states": known.size()}


static func _trace(n: Dictionary) -> Array:
	var actions := []
	while n.up != null:
		actions.push_front(n.a)
		n = n.up
	return actions


## Runs the real Sim for one move or one wait. Returns {} if nothing moved.
static func _step(level: LevelData, n: Dictionary, asked: Vector2i, cycle: int, pace: int) -> Dictionary:
	var sim := Sim.new(level)
	sim.start()
	sim.seek(n.t)
	sim.pos = n.p
	sim.rules.reversed = n.r
	sim.pressed = n.s.duplicate()
	sim.exit = n.x
	sim.tiles = n.c.duplicate()
	sim.fired = n.f.duplicate()
	sim.steps = n.st.duplicate()
	sim.twin = n.tw
	sim.moves = n.ph
	if asked != Vector2i.ZERO:
		sim.request_move(asked)
	for i in pace if cycle > 1 else 1:
		sim.tick()
	if asked != Vector2i.ZERO and sim.moves == n.ph and sim.state != Sim.State.FAILED:
		return {}
	var t := (int(n.t) + pace) % cycle if cycle > 1 else 0
	var s := {}
	for cell in level.switches:  # fixed order, so equal sets compare equal
		if sim.pressed.has(cell):
			s[cell] = true
	var ck: String = n.ck
	if sim.tiles != n.c or sim.fired.size() != n.f.size():
		var cells := sim.tiles.keys()
		cells.sort()
		ck = "%s%s" % [cells.map(func(c: Vector2i) -> String: return "%s%s" % [c, sim.tiles[c]]), level.rewrites.map(func(r: Dictionary) -> bool: return sim.fired.has(r.id))]
	return {"p": sim.pos, "r": sim.rules.reversed, "s": s, "x": sim.exit, "c": sim.tiles, "f": sim.fired, "st": sim.steps, "ck": ck, "tw": sim.twin, "ph": sim.moves % LevelData.SPIKE_STEPS if "spikes" in level.mechanics else 0,
		"t": t, "m": n.m + sim.moves - int(n.ph), "up": n, "a": asked,
		"done": sim.state == Sim.State.COMPLETED, "failed": sim.state == Sim.State.FAILED}


static func _lcm(a: int, b: int) -> int:
	var x := a
	var y := b
	while y != 0:
		var r := x % y
		x = y
		y = r
	@warning_ignore("integer_division")
	return a / x * b
