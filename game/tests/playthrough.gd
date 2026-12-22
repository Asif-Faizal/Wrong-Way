extends SceneTree
## godot --headless --path game --fixed-fps 60 -s tests/playthrough.gd
## Plays every level of World 01 at par through the real scene, with board,
## character, signs and cards, and checks that each one ends on its results.

var _failed := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var worlds: Array = JSON.parse_string(FileAccess.get_file_as_string("res://levels/catalog.json")).worlds
	for id in worlds[0].levels:
		await _play(main, id)
	print("playthrough: %d levels, %d failed" % [worlds[0].levels.size(), _failed])
	quit(1 if _failed > 0 else 0)


func _play(main: Node, id: String) -> void:
	var actions: Array = Solver.solve(LevelData.load_id(id)).actions
	main._load("test", {"level_id": id})
	main._start()
	var sim: Sim = main.sim
	var i := 0
	while sim.state == Sim.State.PLAYING and sim.tick_count < 60 * 120:
		if sim.tick_count % Sim.MOVE_TICKS == 0 and i < actions.size():
			if actions[i] != Vector2i.ZERO:
				main._move(actions[i])
			i += 1
		await physics_frame
	for wait in 90:
		await physics_frame
	var fine: bool = sim.state == Sim.State.COMPLETED and sim.moves == sim.level.par \
			and main.hud.card.get("title") == "cleared" \
			and main.walker.position.distance_to(main.board.feet(sim.pos)) < 1.0
	if not fine:
		_failed += 1
		printerr("FAIL %s: state %s, %d moves, card %s" % [id, sim.state, sim.moves, main.hud.card.get("title")])
