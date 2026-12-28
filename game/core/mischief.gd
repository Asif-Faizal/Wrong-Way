class_name Mischief
extends RefCounted
## Picks at most one authored response to what the player just did.
## Reads gameplay signals only. It cannot change the board, so it can never
## make a level unsolvable. Same inputs give the same lines.

const RUSH_TICKS := 9  # 150 ms at 60 ticks a second

var table: Dictionary
var fails := 0
var helped := false  # this attempt has a marked route

var _per_level := {}
var _per_attempt := {}
var _lines_this_attempt := 0
var _last_input_tick := -1000
var _rushing := false
var _moves_since_rule := -1
var _last_fail := {}
var _revealed := false
var _turned_at := -1000
var _rewritten_at := -1000
var _broken := {}
var _slid := false
static var _this_world := {}  # events capped once per world, for as long as the game runs


func _init(event_table := {}) -> void:
	table = event_table
	if table.is_empty():
		table = JSON.parse_string(FileAccess.get_file_as_string("res://levels/mischief.json"))


## Call at the start of every attempt.
func begin_attempt() -> void:
	_per_attempt.clear()
	_lines_this_attempt = 0
	_last_input_tick = -1000
	_rushing = false
	_moves_since_rule = -1
	_revealed = false
	_turned_at = -1000
	_rewritten_at = -1000
	_broken.clear()


func note_input(tick: int) -> void:
	_rushing = _rushing or tick - _last_input_tick < RUSH_TICKS
	_last_input_tick = tick


## Feeds one Sim event. Returns {} or {id, line, pose, pulse}.
func respond(event: Dictionary, sim: Sim) -> Dictionary:
	match event.type:
		"moved":
			_slid = event.get("slid", 0) > 0
			if _moves_since_rule >= 0:
				_moves_since_rule += 1
		"rule_changed":
			_moves_since_rule = 0
		"turned":
			_turned_at = sim.tick_count
		"blocked":
			if event.get("locked", false):
				return _pick("locked", {}, sim)
		"crumbled":
			_broken[event.cell] = true
		"rewritten":
			_rewritten_at = sim.tick_count
			return _authored(event, sim)
		"warped":
			return _pick("warped", {"level": sim.level.id}, sim)
		"fake_exit":
			_revealed = true
			return _pick("fake_exit", {"visit": event.visit, "level": sim.level.id}, sim)
		"failed":
			fails += 1
			var signals := {
				"reason": event.reason,
				"same_spot": _last_fail.get("cell") == event.cell and _last_fail.get("reason") == event.reason,
				"rushing": _rushing,
				"hidden_floor": "invisible_path" in sim.level.mechanics,
				"delayed": sim.level.delay_ticks > 0,
				"just_turned": sim.tick_count - _turned_at < 90,
				"slid": _slid,
				"broke": _broken.has(event.cell),
				"just_rewritten": sim.tick_count - _rewritten_at < 90,
				"fails": fails,
				"moves_since_rule": _moves_since_rule,
				"horizontal": event.asked.x != 0,
				"dir": "left" if event.asked.x < 0 else "right",
			}
			_last_fail = event
			return _pick("fail", signals, sim)
		"completed":
			return _pick("clear", {"helped": helped, "at_par": not helped and sim.moves <= sim.level.par, "fails": fails, "revealed": _revealed, "level": sim.level.id, "tricky": not sim.level.mechanics.is_empty()}, sim)
		"idle":
			return _pick("idle", {}, sim)
	return {}


## A line written in the level file, for one change of the maze. Said the first
## time it happens in a level, within the same limit per attempt.
func _authored(event: Dictionary, sim: Sim) -> Dictionary:
	var id := "rewrite_%s" % event.id
	if event.line == "" or not sim.level.mischief or _per_level.has(id) or _lines_this_attempt >= int(table.max_per_attempt):
		return {}
	_per_level[id] = 1
	_lines_this_attempt += 1
	return {"id": id, "line": event.line, "pose": "stare", "pulse": ""}


func _pick(trigger: String, signals: Dictionary, sim: Sim) -> Dictionary:
	if not sim.level.mischief or (trigger != "clear" and _lines_this_attempt >= int(table.max_per_attempt)):
		return {}
	if trigger in ["fake_exit", "idle"] and _exit_distance(sim) <= int(table.silent_within):
		return {}
	var best := {}
	for e in table.events:
		if e.trigger != trigger or not _eligible(e, signals) or _this_world.has([e.id, sim.level.world_id]):
			continue
		if best.is_empty() or e.priority > best.priority:
			best = e
	if best.is_empty():
		return {}
	var used: int = _per_level.get(best.id, 0)
	_per_level[best.id] = used + 1
	if best.has("per_world"):
		_this_world[[best.id, sim.level.world_id]] = true
	_per_attempt[best.id] = _per_attempt.get(best.id, 0) + 1
	_lines_this_attempt += 1
	var line: String = best.lines[used % best.lines.size()]
	var pulse: String = best.get("pulse", "")
	if signals.get("visit", 99) < best.get("pulse_from_visit", 0):
		pulse = ""
	return {"id": best.id, "line": line.replace("{dir}", signals.get("dir", "")), "pose": best.pose, "pulse": pulse}


func _eligible(e: Dictionary, s: Dictionary) -> bool:
	if _per_level.get(e.id, 0) >= e.get("per_level", 9999):
		return false
	if _per_attempt.get(e.id, 0) >= e.get("per_attempt", 9999):
		return false
	var w: Dictionary = e.when
	for key in ["reason", "same_spot", "rushing", "horizontal", "at_par", "revealed", "visit", "hidden_floor", "delayed", "just_turned", "broke", "slid", "just_rewritten", "level", "fails", "tricky", "helped"]:
		if w.has(key) and s.get(key) != w[key]:
			return false
	if w.has("min_visit") and s.visit < w.min_visit:
		return false
	if w.has("min_fails") and s.fails < w.min_fails:
		return false
	if w.has("max_moves_since_rule") and (s.moves_since_rule < 0 or s.moves_since_rule > w.max_moves_since_rule):
		return false
	return true


## Shortest walk to the real exit, ignoring moving walls.
static func _exit_distance(sim: Sim) -> int:
	var seen := {sim.pos: 0}
	var queue: Array[Vector2i] = [sim.pos]
	while not queue.is_empty():
		var p: Vector2i = queue.pop_front()
		if p == sim.exit:
			return seen[p]
		for d in Rules.DIRS.values():
			var q: Vector2i = p + d
			if not seen.has(q) and not sim.at(q) in "#_T":
				seen[q] = seen[p] + 1
				queue.append(q)
	return 9999


func is_rushing() -> bool:
	return _rushing


## Whether the last move ended in a slide.
func slid() -> bool:
	return _slid


## Whether this cell was cracked floor until they stepped off it.
func broke(cell: Vector2i) -> bool:
	return _broken.has(cell)
