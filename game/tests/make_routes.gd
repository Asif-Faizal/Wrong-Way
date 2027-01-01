extends SceneTree
## godot --headless --path game -s tests/make_routes.gd -- 2
## Prints the route of every level of the worlds named (all with none), as
## `ROUTE <level> [[x,y],...]`. A saved route that still wins is kept, so only
## changed levels are solved again. tools/build.sh routes saves them.


func _init() -> void:
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://levels/catalog.json"))
	var only := OS.get_cmdline_user_args()
	var bad := 0
	for w in catalog.worlds:
		if not only.is_empty() and not str(int(w.id)) in only:
			continue
		for id in w.levels:
			var d := LevelData.load_id(id)
			var cells := Help.saved_route(id)
			if cells.is_empty() or not Solver.follows(d, cells):
				cells = Solver.route(d)
			if cells.is_empty() or not Solver.follows(d, cells):
				bad += 1
				print("FAIL %s: no route at a human pace" % id)
			else:
				print("ROUTE %s %s" % [id, JSON.stringify(cells.map(func(c: Vector2i) -> Array: return [c.x, c.y]))])
	quit(1 if bad > 0 else 0)
