class_name LevelData
extends RefCounted
## Parses and validates one level file. Pure data: no nodes, no rendering.

const SCHEMA_VERSION := 1
const TICKS_PER_SECOND := 60
## H is hidden floor, V shows it, S is a switch, C is cracked floor, T is a trapdoor, I is ice, D is a door,
## Q is where the twin starts, 1 to 3 are spikes. The rest are in docs/level-format.md.
const LEGEND := "#._PXERHVSCTIDQ123"
## Spikes come up on every third step.
const SPIKE_STEPS := 3
const NOBODY := Vector2i(-1, -1)
const MECHANICS := [
	"reverse_controls", "fake_exit", "moving_walls", "invisible_path",
	"temporary_passage", "delayed_movement", "rotating_maze", "conditional_exit",
	"crumbling_floor", "rewrites", "trapdoors", "shadow",
	"ice", "doors", "spikes", "beams", "twin",
]

var id := ""
var code := ""
var name := ""
var world_id := 0
var content_version := 1
var mechanics: Array = []
var par := 0
var mischief := true
var cols := 0
var rows := 0
var cells: PackedStringArray = []
var start := Vector2i.ZERO
var exit := Vector2i.ZERO
## Each wall: {id, path: Array[Vector2i], beat_ticks: int, start: int}
var walls: Array[Dictionary] = []
## Each passage: {id, cells: Array[Vector2i], open_ticks, every_ticks, offset_ticks}
var passages: Array[Dictionary] = []
var switches: Array[Vector2i] = []
## Changes the maze makes to itself, each at most once per attempt:
## {id, at: Array[Vector2i], after: String, set: {cell: tile}, exit_to: Vector2i or null, exit_leaves: String, line: String}
var rewrites: Array[Dictionary] = []
var delay_ticks := 0   # each move lands this long after the swipe
var turn_ticks := 0    # the maze turns a quarter this often, 0 is never
var show_ticks := 0    # how long a marker shows the hidden floor
var shadow := 0        # a shadow repeats your steps this many moves behind, 0 is none
## Doors in a ring: walk into one, come out of the next. cell -> cell
var doors := {}
var door_ring := {}    # cell -> which ring it belongs to, from 0
## Each beam: {id, cells: Array[Vector2i], on_ticks, every_ticks, offset_ticks}
var beams: Array[Dictionary] = []
var twin_start := NOBODY
var twin := ""         # "mirror" swaps its left and right, "opposite" swaps everything
var hint := ""         # shown until the first move
var errors: PackedStringArray = []


static func load_id(level_id: String, params := {}) -> LevelData:
	var path := "res://levels/%s.json" % level_id
	if not level_id.is_valid_filename() or not FileAccess.file_exists(path):
		var bad := LevelData.new()
		bad.errors.append("no level with id '%s'" % level_id)
		return bad
	return parse(JSON.parse_string(FileAccess.get_file_as_string(path)), params)


static func parse(raw: Variant, params := {}) -> LevelData:
	var d := LevelData.new()
	d._parse(raw, params)
	return d


func is_valid() -> bool:
	return errors.is_empty()


func at(p: Vector2i) -> String:
	if p.x < 0 or p.y < 0 or p.x >= cols or p.y >= rows:
		return "#"
	return cells[p.y][p.x]


static func _is_num(v: Variant) -> bool:
	return v is float or v is int


func _parse(raw: Variant, params: Dictionary) -> void:
	if not raw is Dictionary:
		errors.append("level is not a JSON object")
		return
	if raw.get("schema_version") != SCHEMA_VERSION:
		errors.append("schema_version must be %d, got %s" % [SCHEMA_VERSION, raw.get("schema_version")])
		return
	id = str(raw.get("level_id", ""))
	code = str(raw.get("code", ""))
	name = str(raw.get("name", ""))
	world_id = int(raw.get("world_id", 0))
	if id.is_empty():
		errors.append("level_id is missing")
	if _is_num(raw.get("content_version")):
		content_version = int(raw["content_version"])
	mischief = raw.get("mischief", true) == true
	if _is_num(raw.get("par")) and raw["par"] > 0:
		par = int(raw["par"])
	else:
		errors.append("par must be a positive number")
	var objective: Variant = raw.get("objective")
	if not objective is Dictionary or objective.get("type") != "reach_exit":
		errors.append("objective.type must be 'reach_exit'")
	if raw.get("mechanics") is Array:
		mechanics = raw["mechanics"]
		for m in mechanics:
			if not m in MECHANICS:
				errors.append("unknown mechanic '%s'" % m)
	else:
		errors.append("mechanics must be a list")
	hint = str(raw.get("hint", ""))
	_parse_map(raw.get("map"))
	if errors.is_empty():
		_parse_walls(raw.get("walls", []), params)
		_parse_passages(raw.get("passages", []), params)
		_parse_rewrites(raw.get("rewrites", []))
		if raw.has("shadow") != ("shadow" in mechanics):
			errors.append("'shadow' and mechanic 'shadow' must appear together")
		elif raw.has("shadow"):
			var behind: Variant = params.get("shadow", raw["shadow"])
			if _is_num(behind) and behind >= 2 and behind <= 8:
				shadow = int(behind)
			else:
				errors.append("shadow must be 2 to 8 moves")
		_parse_doors(raw.get("doors", []))
		_parse_beams(raw.get("beams", []), params)
		_parse_twin(raw)
		_check_tile_use("I", "ice")
		_check_tile_use("E", "fake_exit")
		_check_tile_use("C", "crumbling_floor")
		delay_ticks = _timing(raw, params, "delay", "delayed_movement", 0.1, 2.0)
		turn_ticks = _timing(raw, params, "turn", "rotating_maze", 2.0, 30.0)
		show_ticks = _timing(raw, params, "show", "invisible_path", 0.5, 30.0)


## One value in seconds that a mechanic needs. Returns ticks.
func _timing(raw: Dictionary, params: Dictionary, key: String, mechanic: String, low: float, high: float) -> int:
	if raw.has(key) != (mechanic in mechanics):
		errors.append("'%s' and mechanic '%s' must appear together" % [key, mechanic])
		return 0
	if not raw.has(key):
		return 0
	var v: Variant = params.get(key, raw[key])
	if not _is_num(v) or v < low or v > high:
		errors.append("%s must be %s to %s seconds" % [key, low, high])
		return 0
	return roundi(v * TICKS_PER_SECOND)


func _parse_map(map: Variant) -> void:
	if not map is Array or map.is_empty():
		errors.append("map must be a list of rows")
		return
	rows = map.size()
	cols = str(map[0]).length()
	var starts := 0
	var exits := 0
	for y in rows:
		var row := str(map[y])
		if row.length() != cols:
			errors.append("map row %d is %d wide, expected %d" % [y, row.length(), cols])
			return
		for x in cols:
			var c := row[x]
			if not c in LEGEND:
				errors.append("unknown tile '%s' at (%d, %d)" % [c, x, y])
			if c == "P":
				starts += 1
				start = Vector2i(x, y)
			elif c == "X":
				exits += 1
				exit = Vector2i(x, y)
			elif c == "S":
				switches.append(Vector2i(x, y))
			elif c == "Q":
				if twin_start != NOBODY:
					errors.append("map can have only one twin 'Q'")
				twin_start = Vector2i(x, y)
		cells.append(row)
	if starts != 1:
		errors.append("map needs exactly one start 'P', found %d" % starts)
	if exits != 1:
		errors.append("map needs exactly one real exit 'X', found %d" % exits)
	_check_tile_use("R", "reverse_controls")
	_check_tile_use("H", "invisible_path")
	_check_tile_use("V", "invisible_path")
	_check_tile_use("T", "trapdoors")
	_check_tile_use("S", "conditional_exit")
	_check_tile_use("D", "doors")
	_check_tile_use("Q", "twin")
	if ("1" in "".join(cells) or "2" in "".join(cells) or "3" in "".join(cells)) != ("spikes" in mechanics):
		errors.append("tiles '1' to '3' and mechanic 'spikes' must appear together")


func _check_tile_use(tile: String, mechanic: String) -> void:
	var used := false
	for row in cells:
		used = used or tile in row
	for r in rewrites:
		used = used or tile in r.set.values() or (r.exit_to != null and r.exit_leaves == tile)
	if used != (mechanic in mechanics):
		errors.append("tile '%s' and mechanic '%s' must appear together" % [tile, mechanic])


func _parse_walls(raw: Variant, params: Dictionary) -> void:
	if not raw is Array:
		errors.append("walls must be a list")
		return
	if raw.is_empty() == ("moving_walls" in mechanics):
		errors.append("walls and mechanic 'moving_walls' must appear together")
	for w in raw:
		if not w is Dictionary or not w.get("path") is Array or w["path"].size() < 2:
			errors.append("each wall needs a path of at least two cells")
			continue
		var wall_id := str(w.get("id", "?"))
		var beat: Variant = params.get("beat", w.get("beat"))
		if not _is_num(beat) or beat < 0.25 or beat > 10.0:
			errors.append("wall '%s' beat must be 0.25 to 10 seconds" % wall_id)
			continue
		var path: Array[Vector2i] = []
		for p in w["path"]:
			if not p is Array or p.size() != 2 or not _is_num(p[0]) or not _is_num(p[1]):
				errors.append("wall '%s' has a malformed path cell" % wall_id)
				return
			var cell := Vector2i(int(p[0]), int(p[1]))
			if at(cell) in "#_XP":
				errors.append("wall '%s' path crosses a blocked tile at %s" % [wall_id, cell])
			path.append(cell)
		var first := int(w.get("start", 0))
		if first < 0 or first >= path.size():
			errors.append("wall '%s' start is outside its path" % wall_id)
			continue
		walls.append({"id": wall_id, "path": path, "beat_ticks": roundi(beat * TICKS_PER_SECOND), "start": first})


func _parse_passages(raw: Variant, params: Dictionary) -> void:
	if not raw is Array:
		errors.append("passages must be a list")
		return
	if raw.is_empty() == ("temporary_passage" in mechanics):
		errors.append("passages and mechanic 'temporary_passage' must appear together")
	for p in raw:
		if not p is Dictionary or not p.get("cells") is Array or p["cells"].is_empty():
			errors.append("each passage needs a list of cells")
			continue
		var name_ := str(p.get("id", "?"))
		var open: Variant = params.get("open", p.get("open"))
		var every: Variant = p.get("every")
		var offset: Variant = p.get("offset", 0.0)
		if not _is_num(open) or not _is_num(every) or not _is_num(offset) or open < 0.5 or every < open + 0.5 or offset < 0:
			errors.append("passage '%s' must open for 0.5 s or more and close for 0.5 s or more" % name_)
			continue
		var list: Array[Vector2i] = []
		for c in p["cells"]:
			if not c is Array or c.size() != 2 or not _is_num(c[0]) or not _is_num(c[1]):
				errors.append("passage '%s' has a malformed cell" % name_)
				return
			var cell := Vector2i(int(c[0]), int(c[1]))
			if at(cell) != ".":
				errors.append("passage '%s' needs plain floor at %s" % [name_, cell])
			list.append(cell)
		passages.append({
			"id": name_, "cells": list, "open_ticks": roundi(open * TICKS_PER_SECOND),
			"every_ticks": roundi(every * TICKS_PER_SECOND), "offset_ticks": roundi(offset * TICKS_PER_SECOND),
		})


## Rings of doors. Every D tile is in exactly one, and the last leads to the first.
func _parse_doors(raw: Variant) -> void:
	if not raw is Array:
		errors.append("doors must be a list")
		return
	for ring in raw.size():
		var cells_: Array[Vector2i] = []
		for c in raw[ring] if raw[ring] is Array else []:
			if not c is Array or c.size() != 2 or not _is_num(c[0]) or not _is_num(c[1]) or at(Vector2i(int(c[0]), int(c[1]))) != "D":
				errors.append("doors ring %d has a cell that is not a 'D': %s" % [ring + 1, c])
				return
			cells_.append(Vector2i(int(c[0]), int(c[1])))
		if cells_.size() < 2:
			errors.append("doors ring %d needs two doors or more" % (ring + 1))
		for i in cells_.size():
			if doors.has(cells_[i]):
				errors.append("door %s is used twice" % cells_[i])
			doors[cells_[i]] = cells_[(i + 1) % cells_.size()]
			door_ring[cells_[i]] = ring
	for y in rows:
		for x in cols:
			if at(Vector2i(x, y)) == "D" and not doors.has(Vector2i(x, y)):
				errors.append("door (%d, %d) leads nowhere" % [x, y])


func _parse_beams(raw: Variant, params: Dictionary) -> void:
	if not raw is Array:
		errors.append("beams must be a list")
		return
	if raw.is_empty() == ("beams" in mechanics):
		errors.append("'beams' and mechanic 'beams' must appear together")
	for b in raw:
		if not b is Dictionary or not b.get("cells") is Array or b["cells"].is_empty():
			errors.append("each beam needs a list of cells")
			continue
		var name_ := str(b.get("id", "?"))
		var on: Variant = params.get("on", b.get("on"))
		var every: Variant = b.get("every")
		var offset: Variant = b.get("offset", 0.0)
		if not _is_num(on) or not _is_num(every) or not _is_num(offset) or on < 0.25 or every < on + 0.75 or offset < 0:
			errors.append("beam '%s' must be on for 0.25 s or more and off for 0.75 s or more" % name_)
			continue
		var list: Array[Vector2i] = []
		for c in b["cells"]:
			if not c is Array or c.size() != 2 or not _is_num(c[0]) or not _is_num(c[1]):
				errors.append("beam '%s' has a malformed cell" % name_)
				return
			var cell := Vector2i(int(c[0]), int(c[1]))
			if at(cell) in "#PXQ":
				errors.append("beam '%s' cannot cross %s" % [name_, cell])
			if not list.is_empty() and cell.x != list[0].x and cell.y != list[0].y:
				errors.append("beam '%s' is not a straight line" % name_)
			list.append(cell)
		beams.append({
			"id": name_, "cells": list, "on_ticks": roundi(on * TICKS_PER_SECOND),
			"every_ticks": roundi(every * TICKS_PER_SECOND), "offset_ticks": roundi(offset * TICKS_PER_SECOND),
		})


func _parse_twin(raw: Dictionary) -> void:
	if raw.has("twin") != ("twin" in mechanics):
		errors.append("'twin' and mechanic 'twin' must appear together")
	elif raw.has("twin"):
		twin = str(raw["twin"])
		if not twin in ["mirror", "opposite"]:
			errors.append("twin must be 'mirror' or 'opposite'")


## A rewrite fires when the player steps on one of its `at` cells. It may not
## touch the cell under the player, so it can never be the thing that kills.
func _parse_rewrites(raw: Variant) -> void:
	if not raw is Array:
		errors.append("rewrites must be a list")
		return
	if raw.is_empty() == ("rewrites" in mechanics):
		errors.append("'rewrites' and mechanic 'rewrites' must appear together")
	var ids := []
	for r in raw:
		if not r is Dictionary or not r.get("at") is Array or r["at"].is_empty():
			errors.append("each rewrite needs a list of 'at' cells")
			continue
		var name_ := str(r.get("id", ""))
		if name_ == "" or name_ in ids:
			errors.append("each rewrite needs its own id, got '%s'" % name_)
		var after := str(r.get("after", ""))
		if after != "" and not after in ids:
			errors.append("rewrite '%s' comes after '%s', which is not above it" % [name_, after])
		ids.append(name_)
		var at_cells: Array[Vector2i] = []
		for c in r["at"]:
			at_cells.append(_rewrite_cell(c, name_))
		var changes := {}
		for c in r.get("set", []):
			if not c is Array or c.size() != 3 or not str(c[2]) in ["#", ".", "_", "C", "I"]:
				errors.append("rewrite '%s' can only set '#', '.', '_', 'C' or 'I', as [x, y, tile]" % name_)
				continue
			changes[_rewrite_target(c, name_, at_cells)] = str(c[2])
		var exit_to: Variant = null
		if r.has("exit_to"):
			exit_to = _rewrite_target(r["exit_to"], name_, at_cells)
			if changes.has(exit_to):
				errors.append("rewrite '%s' sets the cell the exit moves to" % name_)
		elif changes.is_empty():
			errors.append("rewrite '%s' changes nothing" % name_)
		var leaves := str(r.get("exit_leaves", "."))
		if not leaves in ["#", ".", "_", "C", "E"]:
			errors.append("rewrite '%s' cannot leave '%s' behind" % [name_, leaves])
		rewrites.append({"id": name_, "at": at_cells, "after": after, "set": changes,
			"exit_to": exit_to, "exit_leaves": leaves, "line": str(r.get("line", ""))})


func _rewrite_cell(c: Variant, name_: String) -> Vector2i:
	if c is Array and c.size() >= 2 and _is_num(c[0]) and _is_num(c[1]):
		var cell := Vector2i(int(c[0]), int(c[1]))
		if cell.x >= 0 and cell.y >= 0 and cell.x < cols and cell.y < rows:
			return cell
	errors.append("rewrite '%s' has a cell outside the map: %s" % [name_, c])
	return Vector2i.ZERO


func _rewrite_target(c: Variant, name_: String, at_cells: Array[Vector2i]) -> Vector2i:
	var cell := _rewrite_cell(c, name_)
	var taken := at(cell) in "SRVDQ123" or cell in at_cells
	for w in walls:
		taken = taken or cell in w.path
	for p in passages:
		taken = taken or cell in p.cells
	for b in beams:
		taken = taken or cell in b.cells
	if taken:
		errors.append("rewrite '%s' cannot change %s" % [name_, cell])
	return cell
