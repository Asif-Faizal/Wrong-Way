extends SceneTree
## godot --headless --path game -s tests/check_levels.gd -- 2 w03_l04
## Proves every level of the worlds and levels named (all of them with none):
## it loads, it can be finished, its par is the true minimum, the solution
## replays, and from world 02 on it can be finished at three swipes a second
## and nobody can get stuck without either an exit or a way to fail.
## Its saved route, which hints show, must win at a human pace.
## Beams must also leave time to react, see Solver.seconds_with_care.
## Prints one line per level, handy while designing.

var _failed := 0
var _count := 0


func _init() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://levels/catalog.json"))
	var only := OS.get_cmdline_user_args()
	for w in catalog.worlds:
		if only.is_empty() or str(int(w.id)) in only:
			for id in w.levels:
				_check(id, int(w.id))
		else:
			for id in w.levels:
				if id in only:
					_check(id, int(w.id))
	print("levels: %d checked, %d problems" % [_count, _failed])
	quit(1 if _failed > 0 or _count == 0 else 0)


func _bad(id: String, what: String) -> void:
	_failed += 1
	print("FAIL %s: %s" % [id, what])


func _check(id: String, world: int) -> void:
	_count += 1
	var d := LevelData.load_id(id)
	if not d.is_valid():
		_bad(id, "; ".join(d.errors))
		return
	if d.world_id != world:
		_bad(id, "world_id is %d" % d.world_id)
	var s := Solver.solve(d)
	if not s.solved:
		_bad(id, "cannot be finished")
		return
	if s.moves != d.par:
		_bad(id, "par is %d, should be %d" % [d.par, s.moves])
	if not Solver.follows(d, Help.saved_route(id)):
		_bad(id, "its hint does not lead to the exit, run tools/build.sh routes")
	if not _replays(d, s.actions, Sim.MOVE_TICKS):
		_bad(id, "the solution does not replay")
	var note := ""
	if world > 1:
		var walk := Solver.explore(d)
		if walk.seconds < 0:
			_bad(id, "too fast for people")
		note = ", at least %.1f s by hand, %d states" % [walk.seconds, walk.states]
		if not d.beams.is_empty() and Solver.seconds_with_care(d) < 0:
			_bad(id, "its beams leave no time to react")
		if not walk.traps.is_empty():
			_bad(id, "stuck in %d ways, such as at %s" % [walk.traps.size(), walk.traps[0][0]])
	print("ok %s %s: par %d%s" % [id, d.name, s.moves, note])


func _replays(d: LevelData, actions: Array, pace: int) -> bool:
	var sim := Sim.new(d)
	sim.start()
	for a in actions:
		if a != Vector2i.ZERO:
			sim.request_move(a)
		for i in pace:
			sim.tick()
	for i in d.delay_ticks:
		sim.tick()
	return sim.state == Sim.State.COMPLETED
