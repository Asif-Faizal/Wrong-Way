class_name LevelData
extends RefCounted
## Parses and validates one level file. Pure data: no nodes, no rendering.

const SCHEMA_VERSION := 1
const TICKS_PER_SECOND := 60
const LEGEND := "#._PXER"
const MECHANICS := ["reverse_controls", "fake_exit", "moving_walls"]

var id := ""
var code := ""
var name := ""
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
	_parse_map(raw.get("map"))
	if errors.is_empty():
		_parse_walls(raw.get("walls", []), params)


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
		cells.append(row)
	if starts != 1:
		errors.append("map needs exactly one start 'P', found %d" % starts)
	if exits != 1:
		errors.append("map needs exactly one real exit 'X', found %d" % exits)
	_check_tile_use("R", "reverse_controls")
	_check_tile_use("E", "fake_exit")


func _check_tile_use(tile: String, mechanic: String) -> void:
	var used := false
	for row in cells:
		used = used or tile in row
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
