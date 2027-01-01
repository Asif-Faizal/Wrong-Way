extends SceneTree
## godot --path game --fixed-fps 60 -s tests/skins_sheet.gd -- out.png
## A picture of every skin on the character, as the game draws it. Needs a screen
## (or xvfb-run and --rendering-driver opengl3).

const CELL := 150.0
const ACROSS := 10


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Skins.FILE))
	var looks := []
	for slot in Skins.SLOTS:
		for i in data[slot]:
			looks.append([{slot: i.id}, i.id])
	var rows := ceili(looks.size() / float(ACROSS))
	var view := SubViewport.new()
	view.size = Vector2i(int(CELL) * ACROSS, int(CELL + 14) * rows)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var walkers := []
	for i in looks.size():
		var at := Vector2(i % ACROSS, i / ACROSS) * Vector2(CELL, CELL + 14)
		var tile := ColorRect.new()
		tile.color = Palette.CHARCOAL
		tile.position = at + Vector2(2, 2)
		tile.size = Vector2(CELL - 4, CELL - 4)
		view.add_child(tile)
		var name := Label.new()
		name.text = looks[i][1]
		name.position = at + Vector2(4, CELL - 7)
		name.add_theme_font_size_override("font_size", 12)
		view.add_child(name)
		var w := Walker.new()
		w.cell = CELL
		w.wear(looks[i][0])
		view.add_child(w)
		w.place(at + Vector2(CELL * 0.5, CELL * 0.94))
		walkers.append(w)
	for f in 20:
		await process_frame
	for w in walkers:
		if w.look.has("trail"):
			w.place(w.position - Vector2(CELL * 0.6, 0))
			w.hop(w.position + Vector2(CELL * 0.6, 0), false)
	for f in 14:
		await process_frame
	view.get_texture().get_image().save_png(OS.get_cmdline_user_args()[0])
	quit()
