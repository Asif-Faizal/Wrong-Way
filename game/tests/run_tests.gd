extends SceneTree
## godot --headless --path game -s tests/run_tests.gd
## Logic tests only: no rendering, no Flutter.

var _failed := 0
var _checks := 0
var _name := ""


func _init() -> void:
	for m in get_method_list():
		if m.name.begins_with("test_"):
			_name = m.name
			call(m.name)
	print("%d checks, %d failed" % [_checks, _failed])
	quit(1 if _failed > 0 else 0)


func ok(cond: bool, what: String) -> void:
	_checks += 1
	if not cond:
		_failed += 1
		printerr("FAIL %s: %s" % [_name, what])


func eq(a: Variant, b: Variant, what: String) -> void:
	ok(a == b, "%s: got %s, expected %s" % [what, a, b])


func level(rows: Array, mechanics := [], extra := {}) -> LevelData:
	return LevelData.parse({
		"schema_version": 1, "level_id": "test", "code": "t", "name": "t", "par": 1,
		"objective": {"type": "reach_exit"}, "mechanics": mechanics, "map": rows}.merged(extra))


## Plays a string of u/d/l/r (w waits one move) and returns all events.
func play(sim: Sim, script: String, m: Mischief = null, gap := Sim.MOVE_TICKS) -> Array:
	var names := {"u": "up", "d": "down", "l": "left", "r": "right"}
	var log := []
	sim.start()
	for c in script:
		if c != "w":
			if m != null:
				m.note_input(sim.tick_count)
			sim.request_move(Rules.DIRS[names[c]])
		for i in gap:
			sim.tick()
			for e in sim.events:
				var copy := e.duplicate()
				if m != null:
					copy["reply"] = m.respond(e, sim)
				log.append(copy)
			sim.events.clear()
	return log


func lines(log: Array) -> Array:
	return log.filter(func(e): return not e.get("reply", {}).is_empty()).map(func(e): return e.reply.line)


func types(log: Array) -> Array:
	return log.map(func(e): return e.type)


func catalog() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string("res://levels/catalog.json"))


# --- levels ---

func test_every_level_loads_and_par_is_the_true_minimum() -> void:
	for entry in catalog().levels:
		var d := LevelData.load_id(entry.id)
		ok(d.is_valid(), "%s: %s" % [entry.id, "; ".join(d.errors)])
		if not d.is_valid():
			continue
		eq(d.code, entry.code, "%s code matches catalog" % entry.id)
		eq(d.name, entry.name, "%s name matches catalog" % entry.id)
		var s := Solver.solve(d)
		ok(s.solved, "%s is solvable" % entry.id)
		eq(s.moves, d.par, "%s par" % entry.id)


func test_solutions_replay_to_a_clear() -> void:
	for entry in catalog().levels:
		var d := LevelData.load_id(entry.id)
		var sim := Sim.new(d)
		sim.start()
		for a in Solver.solve(d).actions:
			if a != Vector2i.ZERO:
				sim.request_move(a)
			for i in Sim.MOVE_TICKS:
				sim.tick()
		eq(sim.state, Sim.State.COMPLETED, "%s replays" % entry.id)
		eq(sim.moves, d.par, "%s replays at par" % entry.id)


func test_timed_levels_stay_solvable_across_the_lab_beat_range() -> void:
	for mech in catalog().mechanics:
		for p in mech.get("params", []):
			for id in mech.tests:
				var v: float = p.min
				while v <= p.max:
					var d := LevelData.load_id(id, {p.id: v})
					ok(d.is_valid() and Solver.solve(d).solved, "%s with %s = %s" % [id, p.id, v])
					v += p.step


func test_catalog_points_at_real_levels() -> void:
	var c := catalog()
	var ids: Array = c.levels.map(func(l): return l.id)
	for m in c.mechanics:
		ok(not m.tests.is_empty(), "%s has a test" % m.id)
		for t in m.tests:
			ok(t in ids, "%s lists %s" % [m.id, t])
			if m.id != "basics":
				ok(m.id in LevelData.load_id(t).mechanics, "%s uses %s" % [t, m.id])


func test_bad_levels_say_what_is_wrong() -> void:
	var cases := {
		"start": level(["#X", "#."]), "exit": level(["P."]), "wide": level(["PX", "."]),
		"unknown tile": level(["PX?"]), "must appear together": level(["PXR"]),
		"schema_version": LevelData.parse({"schema_version": 9}), "JSON object": LevelData.parse(null),
		"no level with id": LevelData.load_id("nope"), "unknown mechanic": level(["PX"], ["lasers"]),
		"blocked tile": level(["PX#."], ["moving_walls"], {"walls": [{"id": "a", "path": [[2, 0], [3, 0]], "beat": 1}]}),
		"beat must be": level(["PX.."], ["moving_walls"], {"walls": [{"id": "a", "path": [[2, 0], [3, 0]], "beat": 0}]}),
	}
	for needle in cases:
		ok(needle in "; ".join(cases[needle].errors), "error mentions '%s': %s" % [needle, cases[needle].errors])
	ok(not LevelData.load_id("../project").is_valid(), "level ids cannot escape the folder")


# --- movement ---

func test_walls_and_edges_block_without_costing_a_move() -> void:
	var sim := Sim.new(level(["P.X", "#.."]))
	var log := play(sim, "ulldr")
	eq(types(log), ["blocked", "blocked", "blocked", "blocked", "moved"], "events")
	eq(sim.moves, 1, "moves")
	eq(sim.pos, Vector2i(1, 0), "position")


func test_input_is_buffered_not_lost() -> void:
	var sim := Sim.new(level(["P..X"]))
	sim.start()
	for i in 3:
		sim.request_move(Vector2i.RIGHT)
	for i in 40:
		sim.tick()
	eq(sim.pos, Vector2i(2, 0), "two queued, the third dropped")


func test_nothing_moves_unless_playing() -> void:
	var sim := Sim.new(level(["P.X"]))
	sim.request_move(Vector2i.RIGHT)
	sim.tick()
	eq(sim.pos, Vector2i.ZERO, "before start")
	sim.start()
	sim.tick()
	sim.request_move(Vector2i.RIGHT)
	ok(sim.pause(), "pauses")
	var before := sim.tick_count
	for i in 30:
		sim.tick()
	eq(sim.tick_count, before, "clock stops while paused")
	eq(sim.pos, Vector2i.ZERO, "no move while paused")
	ok(sim.resume(), "resumes")
	sim.tick()
	eq(sim.pos, Vector2i(1, 0), "queued move survives the pause")


func test_completion_fires_once() -> void:
	var sim := Sim.new(level(["PX"]))
	var log := play(sim, "rrrr")
	eq(types(log), ["moved", "completed"], "events")
	ok(not sim.pause(), "a finished level cannot be paused")


# --- mechanics ---

func test_reverse_swaps_left_right_only_and_toggles_back() -> void:
	var r := Rules.new()
	r.toggle_reverse()
	eq(r.transform(Vector2i.LEFT), Vector2i.RIGHT, "left")
	eq(r.transform(Vector2i.RIGHT), Vector2i.LEFT, "right")
	eq(r.transform(Vector2i.UP), Vector2i.UP, "up")
	r.toggle_reverse()
	eq(r.transform(Vector2i.LEFT), Vector2i.LEFT, "back to normal")


func test_fake_exit_does_not_finish_the_level() -> void:
	var sim := Sim.new(LevelData.load_id("w01_l04"))
	var log := play(sim, "uuuuuu")
	eq(log[-1].type, "fake_exit", "stepped on the sign")
	eq(sim.state, Sim.State.PLAYING, "still playing")
	eq(sim.moves, 6, "moves as in the plan")
	play(sim, "drru")
	eq(sim.state, Sim.State.COMPLETED, "real exit works")
	eq(sim.moves, 10, "10 moves as in the plan")


func test_wall_moves_on_its_beat_and_flattens() -> void:
	var sim := Sim.new(level(["P..X"], ["moving_walls"], {"walls": [{"id": "a", "path": [[2, 0], [1, 0]], "beat": 1.0}]}))
	sim.start()
	for i in 59:
		sim.tick()
	eq(sim.wall_cell(0), Vector2i(2, 0), "waits for the beat")
	sim.tick()
	eq(sim.wall_cell(0), Vector2i(1, 0), "moves on tick 60")
	for i in 60:
		sim.tick()
	sim.events.clear()
	var log := play(sim, "r")
	eq(sim.pos, Vector2i(1, 0), "steps into the open cell")
	for i in 60:
		sim.tick()
	eq(sim.state, Sim.State.FAILED, "the wall comes back")
	eq(sim.events[-1].reason, "flattened", "reason")


func test_restart_clears_everything() -> void:
	for id in ["w01_l07", "w01_l04", "w01_l10"]:
		var used := Sim.new(LevelData.load_id(id))
		play(used, "uuulrud")
		used.reset()
		var fresh := Sim.new(LevelData.load_id(id))
		for prop in ["state", "tick_count", "pos", "moves", "wall_steps", "visits", "events", "_queue", "_busy_until"]:
			eq(used.get(prop), fresh.get(prop), "%s %s" % [id, prop])
		eq(used.rules.reversed, false, "%s rules" % id)


func test_same_inputs_same_result() -> void:
	var runs := []
	for i in 2:
		var sim := Sim.new(LevelData.load_id("w01_l10"))
		runs.append(str(play(sim, "ulwwwwwuuwuuru", null, 11)))
	eq(runs[0], runs[1], "event logs")


# --- mischief ---

func test_plan_walkthrough_lines_fake_exit() -> void:
	var sim := Sim.new(LevelData.load_id("w01_l04"))
	var m := Mischief.new()
	m.begin_attempt()
	var log := play(sim, "uuuuuu", m, 20)
	eq(lines(log), ["that's a sign."], "reveal")
	log = play(sim, "du", m, 20)
	eq(lines(log), ["still a sign."], "repeat")
	log = play(sim, "du", m, 20)
	eq(lines(log), [], "two lines per attempt at most")
	log = play(sim, "drru", m, 20)
	eq(lines(log), ["fine. you read the icon."], "clear")


func test_plan_walkthrough_lines_reverse() -> void:
	var sim := Sim.new(LevelData.load_id("w01_l07"))
	var m := Mischief.new()
	var said := []
	for i in 3:
		m.begin_attempt()
		sim.reset()
		said += lines(play(sim, "uuul", m, 8))
	eq(said, ["left. you said left.", "same hole. bold.", "slow down. or don't. we enjoy this."], "three rushed falls")
	m.begin_attempt()
	sim.reset()
	eq(lines(play(sim, "uuuruuu", m, 20)), ["you adapted. disturbing."], "clear at par after failing")
	eq(sim.moves, 7, "at par")


func test_no_lines_where_the_level_is_silent() -> void:
	var m := Mischief.new()
	m.begin_attempt()
	var sim := Sim.new(LevelData.load_id("w01_l05"))
	eq(lines(play(sim, "uuuruuldd", m, 20)), [], "1-05 stays quiet")


func test_line_names_the_direction_that_was_swiped() -> void:
	var m := Mischief.new()
	m.begin_attempt()
	var sim := Sim.new(LevelData.load_id("w01_l08"))
	eq(lines(play(sim, "uuuruur", m, 20)), ["right. you said right."], "1-08 fall")


func test_no_idle_line_close_to_the_exit() -> void:
	var m := Mischief.new()
	m.begin_attempt()
	var sim := Sim.new(LevelData.load_id("w01_l07"))
	eq(m.respond({"type": "idle"}, sim).get("id"), "idle", "speaks at the start")
	m = Mischief.new()
	m.begin_attempt()
	play(sim, "uuur")
	eq(m.respond({"type": "idle"}, sim), {}, "silent three moves out")


# --- bridge ---

func test_protocol_accepts_good_and_rejects_bad() -> void:
	var good := Protocol.decode('{"v":1,"type":"load_level","session":"s1","payload":{"level_id":"w01_l04"}}')
	eq(good.command.payload.level_id, "w01_l04", "payload")
	var bad := {
		"nope": "bad_message", "[]": "bad_message", '{"v":2,"type":"load_level"}': "bad_version",
		'{"v":1,"type":"format_disk"}': "unknown_command", '{"v":1,"type":"start_level"}': "missing_session",
		'{"v":1,"type":"load_level","session":"s","payload":3}': "bad_payload",
	}
	for text in bad:
		eq(Protocol.decode(text).get("error", {}).get("code"), bad[text], text)


func test_protocol_round_trip_uses_whole_numbers() -> void:
	var text := Protocol.encode("level_completed", "s", {"moves": 7})
	ok('"moves":7' in text and '"v":1' in text, text)


func test_back_key_does_not_quit_the_runtime() -> void:
	eq(ProjectSettings.get_setting("application/config/quit_on_go_back"), false, "quit_on_go_back")
