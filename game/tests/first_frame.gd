extends SceneTree
## godot --headless --path game -s tests/first_frame.gd
## A slow phone shows the first frame of a room for a second, so it has to be right by itself:
## clear of the system bars while the room opens, and every name on its player once it has.

var _failed := 0


func _initialize() -> void:
	_run.call_deferred()


func ok(cond: bool, what: String) -> void:
	if not cond:
		_failed += 1
		printerr("FAIL first frame: %s" % what)


func _run() -> void:
	var main: Node = load("res://main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main._open_race("test", {"url": "ws://127.0.0.1:9", "ticket": "", "insets": {"top": 0.07, "bottom": 0.04}})
	var race: RaceGame = main.race
	var top: float = race.hud.size.y * 0.07
	ok(is_equal_approx(race.hud.top, top), "the top bar covers the line while the door opens")
	var rows := []
	for y in 9:
		rows.append("." .repeat(Course.COLS))
	var seat := [0, 2, 0, 0, 0, "", 0, [], 0]
	var other := seat.duplicate()
	seat[0] = 2
	other[0] = 5
	race.receive({"t": "track", "lobby": true, "rows": rows, "beams": null, "lines": [], "gates": {}, "walls": null, "boxes": null, "duds": null,
		"names": ["a", "b"], "you": 0, "n": 0, "s": {"p": [seat, other], "end": 0, "n": 0}})
	# No frame has passed since. This is what gets drawn.
	for i in race.walkers.size():
		var gap: Vector2 = race.tags[i].position - race.walkers[i].position
		ok(absf(gap.x + race.tags[i].size.x / 2.0) < 30.0 and gap.y < 0.0, "name %d is at %s, its player at %s" % [i, race.tags[i].position, race.walkers[i].position])
	ok(is_equal_approx(race.panel.bottom, race.hud.bottom) and race.hud.bottom > 0.0, "cards reach under the bar at the bottom")
	print("first frame: %d failed" % _failed)
	quit(1 if _failed > 0 else 0)
