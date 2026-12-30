class_name CourseView
extends Node2D
## Draws the part of the track that is on the screen, in the look of the levels.
## Row 0 is at y = 0 and rows go up the screen.

const GAP := 3.0

var lobby := false

var course: Course
var cell := 43.0
var tick := 0.0
var from_row := 0
var to_row := 0
var broke := {}   # cracked floor that just went: cell -> tick
var flying := {}  # id -> {from, dir, power, start}
var aim := {}     # {from, dir} while a power is held


func mid(c: Vector2) -> Vector2:
	return Vector2((c.x + 0.5) * cell, -(c.y + 0.5) * cell)


func feet(c: Vector2i) -> Vector2:
	return mid(Vector2(c)) + Vector2(0, 0.44 * cell)


func _square(inset := GAP / 2.0) -> Rect2:
	return Rect2(Vector2(-cell, -cell) / 2.0, Vector2(cell, cell)).grow(-inset)


func _draw() -> void:
	if course == null:
		return
	for y in range(maxi(0, from_row), mini(course.rows.size(), to_row + 1)):
		for x in Course.COLS:
			var c := Vector2i(x, y)
			draw_set_transform(mid(Vector2(c)))
			_draw_tile(c)
		if course.lines.has(y):
			draw_set_transform(mid(Vector2(0, y)))
			draw_line(Vector2(-cell * 0.5, cell * 0.5), Vector2(cell * (Course.COLS - 0.5), cell * 0.5), Palette.TRAIL, 2.0)
	for y in range(maxi(0, from_row), mini(course.rows.size(), to_row + 1)):
		if course.beams.has(y):
			_draw_beam(y)
	if lobby:
		_draw_doors()
	if not aim.is_empty():
		_draw_aim()
	for id in flying:
		var f: Dictionary = flying[id]
		var way := minf((tick - f.start) / 6.0, 7.0)
		draw_set_transform(mid(Vector2(f.from) + Vector2(f.dir) * way))
		draw_circle(Vector2.ZERO, cell * 0.34, Palette.BLACK)
		draw_arc(Vector2.ZERO, cell * 0.34, 0, TAU, 24, Palette.WHITE, 2.5)
		draw_power(self, Vector2.ZERO, cell * 0.36, f.power, Palette.WHITE)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_tile(c: Vector2i) -> void:
	var r := _square()
	if tick < course.walls.get(c, 0):
		draw_rect(_square(3.0), Palette.WHITE)
		var left: float = clampf((course.walls[c] - tick) / 240.0, 0.0, 1.0)
		draw_rect(Rect2(-cell * 0.34, -3, cell * 0.68, 6), Palette.SILVER)
		draw_rect(Rect2(-cell * 0.34, -3, cell * 0.68 * left, 6), Palette.BLACK)
		return
	match course.at(c):
		"#":
			draw_rect(r, Palette.SILVER)
		"_":
			_dashed(r.grow(-2.0))
			var gone: float = clampf((tick - broke.get(c, -99.0)) / 18.0, 0.0, 1.0)
			if gone < 1.0:
				draw_rect(r.grow(-cell * 0.5 * gone), Color(Palette.CHARCOAL, 1.0 - gone))
		"C":
			draw_rect(r, Palette.CHARCOAL)
			for line in BoardView.CRACKS:
				draw_polyline(PackedVector2Array(line.map(func(q: Vector2) -> Vector2: return q * cell)), Palette.SILVER, 1.5)
		"T":
			draw_rect(r, Palette.CHARCOAL)
			draw_line(Vector2(0, r.position.y), Vector2(0, r.end.y), BoardView.SEAM, 1.5)
		"O":
			_dashed(r.grow(-2.0))
			for x in [r.position.x + 3.0, r.end.x - 8.0]:
				draw_rect(Rect2(x, r.position.y + 3.0, 5.0, r.size.y - 6.0), Palette.TRAIL)
		"G":
			_draw_gate(c, r)
		"D":
			draw_rect(_square(0.0), Palette.BLACK)
		"S":
			draw_rect(r, Palette.BLACK)
			draw_rect(r, Palette.TRAIL, false, 1.5)
		"X":
			draw_rect(r, Palette.CHARCOAL)
			Palette.draw_exit_mark(self, Vector2.ZERO, cell * 0.56, 3.0)
		_:
			draw_rect(r, Palette.CHARCOAL)
	if course.boxes.has(c) and tick >= course.boxes[c]:
		draw_rect(_square(cell * 0.2), Palette.WHITE)
		draw_circle(Vector2.ZERO, cell * 0.09, Palette.BLACK)
	if course.duds.has(c):
		draw_arc(Vector2.ZERO, cell * 0.3, 0, TAU, 24, Palette.SILVER, 2.0)
		draw_line(Vector2(-cell * 0.13, 0), Vector2(cell * 0.13, 0), Palette.SILVER, 2.5)


## Two doors that look the same, until somebody tries the wrong one.
func _draw_doors() -> void:
	var top := course.rows.size() - 1
	for x: int in [1, 7]:
		var door: bool = course.at(Vector2i(x, top)) == "D"
		draw_set_transform(mid(Vector2(x, top - 0.5)))
		# People stand in it, so it is dark, and the word hangs above it.
		var frame := Rect2(-1.5 * cell + 3, -cell + 3, 3 * cell - 6, 2 * cell - 6)
		var sign := Rect2(-1.5 * cell + 3, -cell - 20, 3 * cell - 6, 23)
		if door:
			draw_rect(frame, Palette.WHITE, false, 3.0)
			draw_circle(Vector2(cell * 1.27, cell * 0.1), 3.5, Palette.WHITE)
			draw_rect(sign, Palette.WHITE)
		Palette.draw_centered(self, Palette.heavy, sign.get_center(), "ready" if door else "not a door.", 15 if door else 13, Palette.BLACK if door else Palette.SILVER)
	draw_set_transform(Vector2.ZERO)


func _draw_gate(c: Vector2i, r: Rect2) -> void:
	if course.gate_open(c.y, tick):
		draw_rect(r, Palette.CHARCOAL)
		draw_rect(Rect2(r.position, Vector2(3, r.size.y)), Palette.WHITE)
		return
	draw_rect(r, Palette.WHITE)
	if c.x == 4:
		var opens: float = course.gates[c.y]
		var words := "shut" if opens == 0 else str(ceili((opens - tick) / 60.0))
		Palette.draw_centered(self, Palette.heavy, Vector2.ZERO, words, int(cell * (0.32 if opens == 0 else 0.6)), Palette.BLACK)


func _draw_beam(y: int) -> void:
	var b: Dictionary = course.beams[y]
	var t := course.beam_clock(y, tick)
	var on: bool = t < b.on
	var left: float = b.every - t
	draw_set_transform(mid(Vector2(0, y)))
	var a := Vector2(-cell / 2.0, 0)
	var z := Vector2(cell * (Course.COLS - 0.5), 0)
	if on:
		draw_line(a, z, Palette.SILVER, cell * 0.3)
		draw_line(a, z, Palette.WHITE, cell * 0.18)
		return
	draw_line(a, z, Palette.WHITE if left < 40.0 else Palette.TRAIL, 2.0)
	for x in [1, 4, 7]:
		var track := Rect2(x * cell - cell * 0.3, cell * 0.3, cell * 0.6, 4.0)
		draw_rect(track, Palette.TRAIL)
		draw_rect(Rect2(track.position, Vector2(track.size.x * left / (b.every - b.on), 4.0)), Palette.WHITE)


func _draw_aim() -> void:
	var c: Vector2i = aim.from
	for i in 7:
		if not course.can_enter(c + aim.dir, tick):
			break
		c += aim.dir
		draw_set_transform(mid(Vector2(c)))
		draw_circle(Vector2.ZERO, cell * 0.08, Palette.WHITE)
		draw_circle(-Vector2(aim.dir.x, -aim.dir.y) * cell * 0.5, cell * 0.08, Palette.WHITE)
	draw_set_transform(mid(Vector2(c)))
	draw_arc(Vector2.ZERO, cell * 0.3, 0, TAU, 24, Palette.WHITE, 2.0)


func _dashed(r: Rect2) -> void:
	for e in [[r.position, Vector2(r.end.x, r.position.y)], [Vector2(r.end.x, r.position.y), r.end],
			[r.end, Vector2(r.position.x, r.end.y)], [Vector2(r.position.x, r.end.y), r.position]]:
		draw_dashed_line(e[0], e[1], Palette.TRAIL, 1.5, 6.0)


static func draw_power(on: CanvasItem, p: Vector2, size: float, power: String, ink: Color) -> void:
	match power:
		"reverse":
			Palette.draw_swap(on, p, size, ink, 2.0)
		"lag":
			Palette.draw_clock(on, p, size, ink, 2.0)
		"wall":
			on.draw_rect(Rect2(p - Vector2(size, size * 0.6) / 2.0, Vector2(size, size * 0.6)), ink)
		"trade":
			Palette.draw_twins(on, p, size, ink)
