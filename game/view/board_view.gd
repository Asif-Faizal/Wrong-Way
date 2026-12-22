class_name BoardView
extends Node2D
## Draws the board from Sim state. Reads only.

const GAP := 3.0

var sim: Sim
var cell := 60.0
var revealed := {}   # fake exits already folded into signs: cell -> seconds since
var trail := {}

var _wall_shown: PackedVector2Array = []


func setup(new_sim: Sim) -> void:
	sim = new_sim
	clear()


func clear() -> void:
	revealed.clear()
	trail.clear()
	_wall_shown.clear()
	if sim != null:
		for i in sim.level.walls.size():
			_wall_shown.append(Vector2(sim.wall_cell(i)))
	queue_redraw()


func fit(area: Rect2) -> void:
	if sim == null:
		return
	cell = minf(minf(area.size.x / sim.level.cols, area.size.y / sim.level.rows), 84.0)
	var size := Vector2(sim.level.cols, sim.level.rows) * cell
	position = (area.position + (area.size - size) / 2.0).round()
	queue_redraw()


func feet(p: Vector2i) -> Vector2:
	return position + Vector2(p.x + 0.5, p.y + 0.94) * cell


func _process(delta: float) -> void:
	if sim == null:
		return
	for k in revealed:
		revealed[k] += delta
	for i in _wall_shown.size():
		_wall_shown[i] = _wall_shown[i].lerp(Vector2(sim.wall_cell(i)), 1.0 - exp(-delta * 22.0))
	queue_redraw()


func _rect(p: Vector2, inset := GAP / 2.0) -> Rect2:
	return Rect2(p * cell, Vector2(cell, cell)).grow(-inset)


func _draw() -> void:
	if sim == null:
		return
	for y in sim.level.rows:
		for x in sim.level.cols:
			_draw_tile(Vector2i(x, y))
	for i in sim.level.walls.size():
		_draw_next(i)
	for i in sim.level.walls.size():
		_draw_wall(i)


func _draw_tile(p: Vector2i) -> void:
	var r := _rect(Vector2(p))
	var mid := r.get_center()
	match sim.level.at(p):
		"#":
			draw_rect(r, Palette.SILVER)
		"_":
			_dashed(r.grow(-2.0))
		"X":
			draw_rect(r, Palette.CHARCOAL)
			Palette.draw_exit_mark(self, mid, cell * 0.56, 3.0)
		"E":
			_draw_fake(p, r)
		"R":
			draw_rect(r, Palette.CHARCOAL)
			if sim.pos == p or trail.has(p):
				draw_rect(r.grow(-3.0), Palette.WHITE, false, 2.0)
			Palette.draw_swap(self, mid, cell * 0.4, Palette.WHITE, 2.5)
		_:
			draw_rect(r, Palette.CHARCOAL)
	if trail.has(p) and not sim.level.at(p) in "XER_":
		draw_circle(mid, cell * 0.07, Palette.TRAIL)


func _draw_fake(p: Vector2i, r: Rect2) -> void:
	draw_rect(r, Palette.CHARCOAL)
	var folded: float = clampf(revealed.get(p, -1.0) / 0.18, 0.0, 1.0) if revealed.has(p) else 0.0
	if folded < 1.0:
		var h := r.size.y * (1.0 - folded)
		draw_rect(Rect2(r.position.x, r.end.y - h, r.size.x, h), Palette.WHITE)
	if folded == 0.0:
		Palette.draw_centered(self, Palette.heavy, r.get_center(), "EXIT", int(cell * 0.2), Palette.BLACK)
	elif folded == 1.0:
		draw_rect(r.grow(-3.0), Palette.SILVER, false, 1.0)
		Palette.draw_centered(self, Palette.text, Vector2(r.get_center().x, r.position.y + cell * 0.17), "sign", int(cell * 0.2), Palette.SILVER)


func _draw_next(i: int) -> void:
	var r := _rect(Vector2(sim.wall_cell(i, 1)), 5.0)
	var l := cell * 0.2
	for c in [[r.position, 1, 1], [Vector2(r.end.x, r.position.y), -1, 1], [Vector2(r.position.x, r.end.y), 1, -1], [r.end, -1, -1]]:
		draw_line(c[0], c[0] + Vector2(l * c[1], 0), Palette.SILVER, 2.0)
		draw_line(c[0], c[0] + Vector2(0, l * c[2]), Palette.SILVER, 2.0)


## Moving walls look different from fixed ones: white, with a bar that empties
## towards the next move.
func _draw_wall(i: int) -> void:
	var r := _rect(_wall_shown[i], 3.0)
	draw_rect(r, Palette.WHITE)
	var left := 1.0 - sim.wall_phase(i)
	var track := Rect2(r.position + Vector2(cell * 0.16, r.size.y / 2.0 - 3.0), Vector2(r.size.x - cell * 0.32, 6.0))
	draw_rect(track, Palette.SILVER)
	draw_rect(Rect2(track.position, Vector2(track.size.x * left, track.size.y)), Palette.BLACK)


func _dashed(r: Rect2) -> void:
	for e in [[r.position, Vector2(r.end.x, r.position.y)], [Vector2(r.end.x, r.position.y), r.end],
			[r.end, Vector2(r.position.x, r.end.y)], [Vector2(r.position.x, r.end.y), r.position]]:
		draw_dashed_line(e[0], e[1], Palette.TRAIL, 1.5, 6.0)
