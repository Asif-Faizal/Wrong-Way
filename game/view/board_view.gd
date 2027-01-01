class_name BoardView
extends Node2D
## Draws the board from Sim state. Reads only.
## The node sits at the centre of the board, so a turning maze is a rotation.
## Signs, marks and bars are drawn upright whichever way the maze is turned.

const GAP := 3.0
const SEAM := Color("36363c")  # just visible on charcoal
const ICE := Color("2b2b31")
const CRACKS := [
	[Vector2(-0.46, -0.16), Vector2(-0.18, -0.1), Vector2(-0.02, -0.26), Vector2(0.12, -0.46)],
	[Vector2(-0.18, -0.1), Vector2(-0.08, 0.14), Vector2(-0.24, 0.46)],
	[Vector2(-0.08, 0.14), Vector2(0.2, 0.08), Vector2(0.46, 0.24)],
]
const TURN_TIME := 0.36
const CRUMBLE_TIME := 0.3
const CHANGE_TIME := 0.8
const EXIT_SPEED := 9.0  # cells a second

var sim: Sim
var cell := 60.0
var revealed := {}   # fake exits already folded into signs: cell -> seconds since
var trail := {}
## Cells a hint says to go to, nearest first. Numbered on the board.
var marks: Array[Vector2i] = []
var reduce_motion := false

var _wall_shown: PackedVector2Array = []
var _shutters: PackedFloat32Array = []  # 0 open, 1 shut
var _glow := 0.0       # how visible the hidden floor is
## Trapdoors that have opened once. They stay open for the rest of the level.
var _known := {}
var _broke := {}       # cracked floor that just went: cell -> seconds since
var _changed := {}     # cells the maze just rewrote: cell -> seconds left
var _exit_from := Vector2.ZERO
var _exit_run := 1.0   # 0 to 1 while the exit walks to its new cell
var _unlock := 0.0     # seconds left of the exit's opening flash
var _turned_from := 0.0
var _turn_t := 1.0


func setup(new_sim: Sim) -> void:
	sim = new_sim
	_known.clear()
	clear()


func clear() -> void:
	revealed.clear()
	trail.clear()
	_wall_shown.clear()
	_shutters.clear()
	_glow = 0.0
	_unlock = 0.0
	_turn_t = 1.0
	_broke.clear()
	_changed.clear()
	_exit_run = 1.0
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


func open_trapdoor(c: Vector2i) -> void:
	_known[c] = true


func crumble(c: Vector2i) -> void:
	_broke[c] = 0.0


## The maze changed itself. New tiles blink; an exit that moved walks there.
func rewrite(cells: Array, exit_from: Vector2i, exit_moved: bool) -> void:
	for c in cells:
		_changed[c] = CHANGE_TIME
	if exit_moved:
		_exit_from = Vector2(exit_from)
		_exit_run = 1.0 if reduce_motion else 0.0
		_changed[sim.exit] = CHANGE_TIME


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
	for k in _broke:
		_broke[k] += delta
	for k in _changed.keys():
		_changed[k] -= delta
		if _changed[k] <= 0.0:
			_changed.erase(k)
	if _exit_run < 1.0:
		_exit_run = minf(1.0, _exit_run + delta * EXIT_SPEED / maxf(2.0, _exit_from.distance_to(Vector2(sim.exit))))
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
	for i in sim.level.beams.size():
		_draw_beam(i)
	for i in sim.level.walls.size():
		_at(Vector2(sim.wall_cell(i, 1)))
		_draw_next()
	for i in sim.level.walls.size():
		_at(_wall_shown[i])
		_draw_wall(i)
	for i in marks.size():
		_at(Vector2(marks[i]))
		_draw_mark(i)
	if _exit_run < 1.0:
		_at(_exit_from.lerp(Vector2(sim.exit), smoothstep(0.0, 1.0, _exit_run)))
		_draw_exit_running()
	draw_set_transform_matrix(Transform2D.IDENTITY)


## 1, 2 and 3 along the top of the cell, each with its own place, so a cell
## that comes up twice shows both.
func _draw_mark(i: int) -> void:
	var r := cell * 0.16
	var c := Vector2((i - 1) * cell * 0.31, -cell * 0.31)
	draw_circle(c, r + 2.0, Palette.BLACK)
	draw_circle(c, r, Palette.WHITE if i == 0 else Palette.SILVER)
	Palette.draw_centered(self, Palette.bold, c, str(i + 1), int(r * 1.5), Palette.BLACK)


func _draw_ground(p: Vector2i) -> void:
	var r := _square()
	match sim.at(p):
		"#":
			draw_rect(r, Palette.SILVER)
		"_":
			_dashed(r.grow(-2.0))
			var gone: float = _broke.get(p, CRUMBLE_TIME) / CRUMBLE_TIME
			if gone < 1.0:
				draw_rect(r.grow(-cell * 0.5 * gone), Color(Palette.CHARCOAL, 1.0 - gone))
		"T":
			_draw_trapdoor(p, r)
		"C":
			draw_rect(r, Palette.CHARCOAL)
			_draw_cracks()
		"I":
			draw_rect(r, ICE)
			for x in [-0.22, 0.02, 0.14]:
				var l := 0.2 if x < 0.1 else 0.1
				draw_line(Vector2(x - l, l * 0.6) * cell, Vector2(x + l, -l * 1.4) * cell, Palette.TRAIL, 2.0)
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
	if _changed.has(p) and fmod(_changed[p], 0.2) < 0.12:
		draw_rect(_square(3.0), Palette.WHITE, false, 2.5)
	match sim.at(p):
		"X" when _exit_run < 1.0:
			pass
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
		"D":
			Palette.draw_door(self, Vector2.ZERO, cell * 0.62, Palette.WHITE, 2.5, sim.level.door_ring[p])
		"1", "2", "3":
			# Out now, out after your next step, or not for a while.
			var steps := sim.spike_in(sim.at(p))
			Palette.draw_spikes(self, Vector2.ZERO, cell * 0.7, Palette.WHITE if steps == 0 else Palette.SILVER, [1.0, 0.4, 0.0][steps])
		".", "P", "H", "Q":
			if trail.has(p):
				draw_circle(Vector2.ZERO, cell * 0.07, Palette.TRAIL)


## Ordinary floor, except for the thin line where the two flaps meet. Once it
## has opened it stays open, so the same one only works once.
func _draw_trapdoor(p: Vector2i, r: Rect2) -> void:
	if _known.has(p):
		_dashed(r.grow(-2.0))
		for x in [r.position.x + 3.0, r.end.x - 8.0]:
			draw_rect(Rect2(x, r.position.y + 3.0, 5.0, r.size.y - 6.0), Palette.TRAIL)
		return
	draw_rect(r, Palette.CHARCOAL)
	draw_line(Vector2(0, r.position.y), Vector2(0, r.end.y), SEAM, 1.5)


## The same three cracks on every cracked tile, so it reads as a kind of floor.
func _draw_cracks() -> void:
	for line in CRACKS:
		var points := PackedVector2Array()
		for q in line:
			points.append(q * cell)
		draw_polyline(points, Palette.SILVER, 1.5)


## The exit mark, leaving. It has legs now.
func _draw_exit_running() -> void:
	var h := cell * 0.28
	var stride := sin(_exit_run * 40.0) * cell * 0.12
	var lift := Vector2(0, -absf(stride) - cell * 0.08)
	draw_rect(Rect2(lift - Vector2(h, h), Vector2(h, h) * 2.0), Palette.BLACK)
	Palette.draw_exit_mark(self, lift, h * 2.0, 3.0, sim.exit_locked())
	for side in [-1.0, 1.0]:
		var hip := lift + Vector2(h * 0.45 * side, h)
		draw_line(hip, hip + Vector2(stride * side, cell * 0.16), Palette.WHITE, 3.0)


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


## A line through every cell it crosses: thin while it is off, with a bar that
## empties towards the next shot, and thick while it is on.
func _draw_beam(i: int) -> void:
	var cells: Array = sim.level.beams[i].cells
	var on := sim.beam_on(i)
	var left := sim.beam_left(i)
	var off_for: float = left * (sim.level.beams[i].every_ticks - sim.level.beams[i].on_ticks)
	var soon := not on and off_for < 30.0
	var upright: bool = cells.size() > 1 and cells[0].x == cells[1].x
	var along := Vector2(0, cell / 2.0) if upright else Vector2(cell / 2.0, 0)
	for c in cells:
		draw_set_transform(_mid(Vector2(c)))
		if on:
			draw_line(-along, along, Palette.SILVER, cell * 0.3)
			draw_line(-along, along, Palette.WHITE, cell * 0.18)
		else:
			draw_line(-along, along, Palette.WHITE if soon else Palette.TRAIL, 2.0)
	if not on:
		for c in cells:
			_at(Vector2(c))
			var track := Rect2(-cell * 0.14, cell * 0.36, cell * 0.28, 4.0)
			draw_rect(track, Palette.TRAIL)
			draw_rect(Rect2(track.position, Vector2(track.size.x * left, 4.0)), Palette.WHITE)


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
