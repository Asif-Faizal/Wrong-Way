class_name BoardView
extends Node2D
## Draws the board from Sim state. Reads only.
## The node sits at the centre of the board, so a turning maze is a rotation.
## Signs, marks and bars are drawn upright whichever way the maze is turned.

const GAP := 3.0
const TURN_TIME := 0.36

var sim: Sim
var cell := 60.0
var revealed := {}   # fake exits already folded into signs: cell -> seconds since
var trail := {}
var reduce_motion := false

var _wall_shown: PackedVector2Array = []
var _shutters: PackedFloat32Array = []  # 0 open, 1 shut
var _glow := 0.0       # how visible the hidden floor is
var _unlock := 0.0     # seconds left of the exit's opening flash
var _turned_from := 0.0
var _turn_t := 1.0


func setup(new_sim: Sim) -> void:
	sim = new_sim
	clear()


func clear() -> void:
	revealed.clear()
	trail.clear()
	_wall_shown.clear()
	_shutters.clear()
	_glow = 0.0
	_unlock = 0.0
	_turn_t = 1.0
	rotation = 0.0
	if sim != null:
		for i in sim.level.walls.size():
			_wall_shown.append(Vector2(sim.wall_cell(i)))
		for i in sim.level.passages.size():
			_shutters.append(0.0 if sim.passage_open(i) else 1.0)
	queue_redraw()


func fit(area: Rect2) -> void:
	if sim == null:
		return
	var across := float(sim.level.cols)
	var down := float(sim.level.rows)
	if sim.level.turn_ticks > 0:  # must fit whichever way it is turned
		across = maxf(across, down)
		down = across
	cell = minf(minf(area.size.x / across, area.size.y / down), 84.0)
	position = area.get_center().round()
	queue_redraw()


## Where the character's feet go for a cell, on the screen.
func feet(p: Vector2i) -> Vector2:
	return position + _mid(Vector2(p)).rotated(rotation) + Vector2(0, 0.44) * cell


func is_turning() -> bool:
	return _turn_t < 1.0


func start_turn() -> void:
	_turned_from = rotation
	_turn_t = 0.0


func flash_exit() -> void:
	_unlock = 0.6


func _process(delta: float) -> void:
	if sim == null:
		return
	for k in revealed:
		revealed[k] += delta
	var quick := 1.0 - exp(-delta * 22.0)
	for i in _wall_shown.size():
		_wall_shown[i] = _wall_shown[i].lerp(Vector2(sim.wall_cell(i)), quick)
	for i in _shutters.size():
		_shutters[i] = lerpf(_shutters[i], 0.0 if sim.passage_open(i) else 1.0, quick)
	_glow = move_toward(_glow, 1.0 if sim.path_shown() else 0.0, delta * 5.0)
	_unlock = maxf(0.0, _unlock - delta)
	if _turn_t < 1.0:
		_turn_t = 1.0 if reduce_motion else minf(1.0, _turn_t + delta / TURN_TIME)
		var target := _turned_from + wrapf(sim.rules.turns * PI / 2.0 - _turned_from, -0.01, TAU - 0.01)
		rotation = lerpf(_turned_from, target, smoothstep(0.0, 1.0, _turn_t))
		if _turn_t >= 1.0:
			rotation = sim.rules.turns * PI / 2.0
	queue_redraw()


func _mid(p: Vector2) -> Vector2:
	return (p + Vector2(0.5, 0.5) - Vector2(sim.level.cols, sim.level.rows) / 2.0) * cell


## Draws the next things around the middle of a cell, upright on the screen.
func _at(p: Vector2) -> void:
	draw_set_transform(_mid(p), -rotation)


func _square(inset := GAP / 2.0) -> Rect2:
	return Rect2(Vector2(-cell, -cell) / 2.0, Vector2(cell, cell)).grow(-inset)


func _draw() -> void:
	if sim == null:
		return
	# Tiles lie flat in the maze and turn with it. What stands on them does not.
	for y in sim.level.rows:
		for x in sim.level.cols:
			var p := Vector2i(x, y)
			draw_set_transform(_mid(Vector2(p)))
			_draw_ground(p)
			_at(Vector2(p))
			_draw_feature(p)
	for i in sim.level.passages.size():
		for c in sim.level.passages[i].cells:
			_at(Vector2(c))
			_draw_passage(i)
	for i in sim.level.walls.size():
		_at(Vector2(sim.wall_cell(i, 1)))
		_draw_next()
	for i in sim.level.walls.size():
		_at(_wall_shown[i])
		_draw_wall(i)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_ground(p: Vector2i) -> void:
	var r := _square()
	match sim.level.at(p):
		"#":
			draw_rect(r, Palette.SILVER)
		"_":
			_dashed(r.grow(-2.0))
		"H":
			# Hidden, it looks exactly like a gap.
			var seen := 1.0 if trail.has(p) or sim.pos == p else _glow
			if seen < 1.0:
				_dashed(r.grow(-2.0))
			draw_rect(r, Color(Palette.CHARCOAL, seen))
			draw_rect(r.grow(-3.0), Color(Palette.SILVER, seen), false, 1.5)
		_:
			draw_rect(r, Palette.CHARCOAL)


func _draw_feature(p: Vector2i) -> void:
	var here := sim.pos == p or trail.has(p)
	match sim.level.at(p):
		"X":
			var locked := sim.exit_locked()
			Palette.draw_exit_mark(self, Vector2.ZERO, cell * 0.56, 3.0, locked)
			if _unlock > 0.0 and fmod(_unlock, 0.2) < 0.12:
				draw_rect(_square(3.0), Palette.WHITE, false, 2.5)
		"E":
			_draw_fake(p)
		"R":
			if here:
				draw_rect(_square(4.5), Palette.WHITE, false, 2.0)
			Palette.draw_swap(self, Vector2.ZERO, cell * 0.4, Palette.WHITE, 2.5)
		"V":
			if sim.path_shown():
				draw_rect(_square(4.5), Palette.WHITE, false, 2.0)
			Palette.draw_eye(self, Vector2.ZERO, cell * 0.5, Palette.WHITE, 2.5)
		"S":
			var down: bool = sim.pressed.has(p)
			Palette.draw_switch(self, Vector2.ZERO, cell * 0.5, Palette.SILVER if down else Palette.WHITE, 2.5, down)
		".", "P", "H":
			if trail.has(p):
				draw_circle(Vector2.ZERO, cell * 0.07, Palette.TRAIL)


func _draw_fake(p: Vector2i) -> void:
	var r := _square()
	var folded: float = clampf(revealed[p] / 0.18, 0.0, 1.0) if revealed.has(p) else 0.0
	if folded < 1.0:
		var h := r.size.y * (1.0 - folded)
		draw_rect(Rect2(r.position.x, r.end.y - h, r.size.x, h), Palette.WHITE)
	if folded == 0.0:
		Palette.draw_centered(self, Palette.heavy, Vector2.ZERO, "EXIT", int(cell * 0.2), Palette.BLACK)
	elif folded == 1.0:
		draw_rect(r.grow(-3.0), Palette.SILVER, false, 1.0)
		Palette.draw_centered(self, Palette.text, Vector2(0, r.position.y + cell * 0.17), "sign", int(cell * 0.2), Palette.SILVER)


## Two shutters that slide in from the sides, and a bar that empties towards
## the next change, open or shut.
func _draw_passage(i: int) -> void:
	var r := _square(3.0)
	var half := lerpf(cell * 0.07, r.size.x / 2.0, _shutters[i])
	draw_rect(Rect2(r.position, Vector2(half, r.size.y)), Palette.WHITE)
	draw_rect(Rect2(r.end.x - half, r.position.y, half, r.size.y), Palette.WHITE)
	if _shutters[i] > 0.9:
		draw_line(Vector2(0, r.position.y), Vector2(0, r.end.y), Palette.BLACK, 2.0)
	var shut := _shutters[i] > 0.5
	_bar(r, sim.passage_left(i), Palette.BLACK if shut else Palette.WHITE, Palette.SILVER if shut else Palette.TRAIL, 0.0 if shut else cell * 0.34)


func _draw_next() -> void:
	var r := _square(5.0)
	var l := cell * 0.2
	for c in [[r.position, 1, 1], [Vector2(r.end.x, r.position.y), -1, 1], [Vector2(r.position.x, r.end.y), 1, -1], [r.end, -1, -1]]:
		draw_line(c[0], c[0] + Vector2(l * c[1], 0), Palette.SILVER, 2.0)
		draw_line(c[0], c[0] + Vector2(0, l * c[2]), Palette.SILVER, 2.0)


## Moving walls look different from fixed ones: white, with a bar that empties
## towards the next move.
func _draw_wall(i: int) -> void:
	var r := _square(3.0)
	draw_rect(r, Palette.WHITE)
	_bar(r, 1.0 - sim.wall_phase(i), Palette.BLACK, Palette.SILVER, 0.0)


func _bar(r: Rect2, left: float, ink: Color, back: Color, y: float) -> void:
	var track := Rect2(Vector2(r.position.x + cell * 0.16, y - 3.0), Vector2(r.size.x - cell * 0.32, 6.0))
	draw_rect(track, back)
	draw_rect(Rect2(track.position, Vector2(track.size.x * left, track.size.y)), ink)


func _dashed(r: Rect2) -> void:
	for e in [[r.position, Vector2(r.end.x, r.position.y)], [Vector2(r.end.x, r.position.y), r.end],
			[r.end, Vector2(r.position.x, r.end.y)], [Vector2(r.position.x, r.end.y), r.position]]:
		draw_dashed_line(e[0], e[1], Palette.TRAIL, 1.5, 6.0)
