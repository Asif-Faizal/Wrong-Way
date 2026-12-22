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
	for id in worlds[0].levels:
		_check_layout(main, id)
	print("playthrough: %d levels, %d failed" % [worlds[0].levels.size(), _failed])
	quit(1 if _failed > 0 else 0)


## With the d-pad and system bars, the board stays clear of signs and line.
func _check_layout(main: Node, id: String) -> void:
	main._apply_settings({"dpad": true})
	main._load("test", {"level_id": id, "insets": {"top": 0.04, "bottom": 0.055}})
	var hud: Hud = main.hud
	var half: Vector2 = Vector2(main.sim.level.cols, main.sim.level.rows) * main.board.cell / 2.0
	var line_top := hud.size.y - hud.inset_bottom - 238.0 - 36.0 - 14.0
	var chips_end := hud.inset_top + 100.0 + 38.0 * (hud.chip_rows - 1) if hud.chip_rows > 0 else hud.inset_top + 60.0
	if main.board.position.y + half.y > line_top or main.board.position.y - half.y < chips_end or hud.inset_top < 30.0:
		_failed += 1
		printerr("FAIL %s: board overlaps the text around it" % id)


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
