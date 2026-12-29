class_name Course
extends RefCounted
## What a phone knows about the race: the track, and what has changed on it.
## The server decides everything. This only answers "what would probably happen",
## so your own steps show at once.

const COLS := 9
const DIRS := {"u": Vector2i(0, 1), "d": Vector2i(0, -1), "l": Vector2i(-1, 0), "r": Vector2i(1, 0)}
const HOLES := ["_", "O", "T"]

var rows: Array = []
var beams := {}   # row -> {every, on, offset}
var lines := {}   # rows you come back to
var gates := {}   # row -> tick it opens. 0 until somebody has reached it
var walls := {}   # thrown walls: cell -> tick they go
var boxes := {}   # cell -> tick it is back
var duds := {}


func read(m: Dictionary) -> void:
	rows = m.rows
	for b in m.beams if m.beams != null else []:
		beams[int(b.y)] = {"every": int(b.every), "on": int(b.on), "offset": int(b.offset)}
	for y in m.lines:
		lines[int(y)] = true
	for y in rows.size():
		if "G" in rows[y]:
			gates[y] = int(m.gates.get(str(y), 0))
	_cells(m.walls, walls)
	_cells(m.boxes, boxes)
	_cells(m.duds, duds)


func _cells(list: Variant, into: Dictionary) -> void:
	for c in list if list != null else []:
		into[Vector2i(int(c[0]), int(c[1]))] = int(c[2])


func at(c: Vector2i) -> String:
	if c.x < 0 or c.x >= COLS or c.y < 0 or c.y >= rows.size():
		return "#"
	return rows[c.y][c.x]


func put(c: Vector2i, tile: String) -> void:
	rows[c.y] = rows[c.y].substr(0, c.x) + tile + rows[c.y].substr(c.x + 1)


func gate_open(y: int, tick: float) -> bool:
	return gates.get(y, 0) > 0 and tick >= gates[y]


func can_enter(c: Vector2i, tick: float) -> bool:
	var tile := at(c)
	if tile == "#" or (tile == "G" and not gate_open(c.y, tick)):
		return false
	return tick >= walls.get(c, 0)


func beam_clock(y: int, tick: float) -> float:
	return fposmod(tick - beams[y].offset, beams[y].every)


## Where swipes the server has not dealt with yet will probably put you.
func guess(from: Vector2i, swipes: Array, reversed: bool, solid: Dictionary, tick: float) -> Vector2i:
	var p := from
	for dir: String in swipes:
		var d: Vector2i = DIRS[dir]
		if reversed:
			d.x = -d.x
		if not can_enter(p + d, tick) or solid.has(p + d):
			continue
		p += d
		if at(p) in HOLES:
			break
	return p
