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

func test_catalog_names_match_the_level_files() -> void:
	# tests/check_levels.gd proves that each one can be finished.
	for entry in catalog().levels:
		var d := LevelData.load_id(entry.id)
		ok(d.is_valid(), "%s: %s" % [entry.id, "; ".join(d.errors)])
		eq(d.code, entry.code, "%s code matches catalog" % entry.id)
		eq(d.name, entry.name, "%s name matches catalog" % entry.id)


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
	for id in ["w01_l07", "w01_l04", "w01_l10", "w01_l12", "w01_l16", "w01_l17", "w01_l18", "w01_l19", "w02_l12", "w03_l12", "w04_l12"]:
		var used := Sim.new(LevelData.load_id(id))
		play(used, "uuulrudllddr", null, 60)
		used.reset()
		var fresh := Sim.new(LevelData.load_id(id))
		for prop in ["state", "tick_count", "pos", "moves", "visits", "pressed", "shown_until", "events", "exit", "tiles", "fired", "steps", "_queue", "_busy_until"]:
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


# --- milestone 6 mechanics ---

func test_hidden_floor_holds_and_a_marker_shows_it_for_a_while() -> void:
	var sim := Sim.new(level(["PV", "XH"], ["invisible_path"], {"show": 1.0}))
	var log := play(sim, "r")
	eq(types(log), ["moved", "path_shown"], "marker")
	ok(sim.path_shown(), "shown")
	for i in 60:
		sim.tick()
	ok(not sim.path_shown(), "fades")
	play(sim, "d")
	eq(sim.state, Sim.State.PLAYING, "still floor when hidden")


func test_passage_opens_blocks_and_shuts_on_you() -> void:
	var data := level(["P.X"], ["temporary_passage"], {"passages": [{"id": "a", "cells": [[1, 0]], "open": 1.0, "every": 3.0, "offset": 1.0}]})
	var sim := Sim.new(data)
	eq(types(play(sim, "r")), ["blocked"], "shut at the start")
	while sim.tick_count < 60:
		sim.tick()
	eq(types(sim.events), ["passage_opened"], "opens on its second")
	sim.events.clear()
	eq(types(play(sim, "r")), ["moved"], "open")
	for i in 60:
		sim.tick()
	eq(sim.state, Sim.State.FAILED, "shut on the player")
	eq(sim.events[-1].reason, "shut", "reason")


func test_delay_lands_moves_late_in_order_and_keeps_them_all() -> void:
	var sim := Sim.new(level(["P.....X"], ["delayed_movement"], {"delay": 0.5}))
	sim.start()
	for i in 5:
		sim.request_move(Vector2i.RIGHT)
		sim.tick()
	eq(sim.pos, Vector2i.ZERO, "nothing yet")
	eq(sim.pending().size(), 5, "all on their way")
	for i in 25:
		sim.tick()
	eq(sim.pos, Vector2i(1, 0), "first lands half a second after its swipe")
	for i in 40:
		sim.tick()
	eq(sim.pos, Vector2i(5, 0), "the rest follow")


func test_turned_maze_keeps_swipes_true_to_the_screen() -> void:
	var data := level(["###", "#P.", "#X#"], ["rotating_maze"], {"turn": 2.0})
	var sim := Sim.new(data)
	sim.start()
	for i in 120:
		sim.tick()
	eq(sim.rules.turns, 1, "one quarter turn")
	# Clockwise: the floor that was to the right is now below, the exit is to the left.
	eq(sim.rules.transform(Vector2i.DOWN), Vector2i.RIGHT, "down the screen")
	eq(sim.rules.transform(Vector2i.LEFT), Vector2i.DOWN, "left on the screen")
	sim.request_move(Vector2i.LEFT)
	sim.tick()
	eq(sim.pos, Vector2i(1, 1), "waits while the maze turns")
	for i in Sim.TURN_LOCK:
		sim.tick()
	eq(sim.state, Sim.State.COMPLETED, "then lands")


func test_swap_and_turn_combine_on_screen_directions() -> void:
	var r := Rules.new()
	r.toggle_reverse()
	r.turns = 1
	eq(r.transform(Vector2i.LEFT), r.to_maze(Vector2i.RIGHT), "swap happens on the screen")
	eq(r.transform(Vector2i.UP), r.to_maze(Vector2i.UP), "up is never swapped")


func test_exit_stays_shut_until_every_switch_is_pressed() -> void:
	var sim := Sim.new(level(["XPS", "#.S"], ["conditional_exit"]))
	var log := play(sim, "l")
	ok(log[0].type == "blocked" and log[0].locked, "locked")
	log = play(sim, "rlr")
	eq(types(log), ["moved", "switch_pressed", "moved", "moved"], "a switch counts once")
	eq(log[1].left, 1, "one to go")
	log = play(sim, "dlul")
	eq(sim.state, Sim.State.COMPLETED, "opens")


func test_rush_line_and_new_lines_fire() -> void:
	var said := func(id: String, script: String, gap: int) -> Array:
		var m := Mischief.new()
		m.begin_attempt()
		return lines(play(Sim.new(LevelData.load_id(id)), script, m, gap))
	eq(said.call("w01_l12", "uu", 20), ["there was a floor. just not there."], "hidden floor")
	eq(said.call("w01_l18", "luuru", 20), ["it's the exit. it's just not open."], "locked exit")
	eq(said.call("w01_l15", "uuu", 40), ["that was you. half a second ago."], "delay")


func test_last_exit_is_behind_you_but_shut() -> void:
	var m := Mischief.new()
	m.begin_attempt()
	var sim := Sim.new(LevelData.load_id("w01_l20"))
	var log := play(sim, "d", m)
	ok(log[0].type == "blocked" and log[0].locked, "one step away, and shut")


func test_lines_fit_the_voice() -> void:
	var table: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://levels/mischief.json"))
	for entry in catalog().levels:
		for r in LevelData.load_id(entry.id).rewrites:
			eq(r.line, r.line.to_lower(), "lowercase")
			ok(r.line.length() <= 46, "short enough: %s" % r.line)
	var ids := {}
	for e in table.events:
		ok(not ids.has(e.id), "%s is unique" % e.id)
		ids[e.id] = true
		ok(Walker.POSES.has(e.pose), "%s pose exists" % e.id)
		for l in e.lines:
			eq(l, l.to_lower(), "lowercase")
			ok(l.length() <= 46, "short enough: %s" % l)


func test_worlds_are_complete_and_in_order() -> void:
	var sizes := [20, 12, 12, 12, 12, 12, 12, 12, 12, 12]
	var c := catalog()
	eq(c.worlds.size(), sizes.size(), "worlds")
	var all := []
	for w in sizes.size():
		eq(c.worlds[w].levels.size(), sizes[w], "levels in world %d" % (w + 1))
		for i in sizes[w]:
			eq(c.worlds[w].levels[i], "w%02d_l%02d" % [w + 1, i + 1], "order")
		all += c.worlds[w].levels
	eq(c.levels.map(func(l): return l.id), all, "the list of levels has every world")


# --- cracked floor, trapdoors, a maze that changes, a shadow ---

func test_cracked_floor_goes_when_you_leave_it() -> void:
	var sim := Sim.new(level(["PC.X"], ["crumbling_floor"]))
	var log := play(sim, "rr")
	eq(types(log), ["moved", "moved", "crumbled"], "events")
	eq(sim.at(Vector2i(1, 0)), "_", "a gap now")
	var m := Mischief.new()
	m.begin_attempt()
	sim.reset()
	eq(sim.at(Vector2i(1, 0)), "C", "whole again after a retry")
	log = play(sim, "rrl", m, 20)
	eq(sim.state, Sim.State.FAILED, "falls into it")
	eq(lines(log), ["you broke that one yourself."], "line")


func test_trapdoor_fails_and_says_so() -> void:
	var m := Mischief.new()
	m.begin_attempt()
	var sim := Sim.new(level(["PTX"], ["trapdoors"]))
	var log := play(sim, "r", m)
	eq(log[-1].reason, "trapdoor", "reason")
	eq(lines(log), ["there was a line. you missed the line."], "line")


func test_exit_moves_once_and_there_is_always_exactly_one() -> void:
	var sim := Sim.new(level(["XP..#"], ["rewrites"], {"rewrites": [
		{"id": "a", "at": [[2, 0]], "exit_to": [4, 0], "exit_leaves": "_", "line": "hm."},
		{"id": "b", "at": [[2, 0]], "after": "a", "exit_to": [0, 0]}]}))
	var m := Mischief.new()
	m.begin_attempt()
	var log := play(sim, "r", m)
	eq(types(log), ["moved", "rewritten"], "one change a step, even with two waiting on the cell")
	eq(lines(log), ["hm."], "the level's own line")
	eq([sim.exit, sim.at(Vector2i(4, 0)), sim.at(Vector2i.ZERO)], [Vector2i(4, 0), "X", "_"], "moved")
	play(sim, "rl")
	eq([sim.exit, sim.at(Vector2i(4, 0))], [Vector2i.ZERO, "."], "and back")


func test_a_change_drops_swipes_made_before_it() -> void:
	var sim := Sim.new(level(["P..X"], ["rewrites"], {"rewrites": [{"id": "a", "at": [[1, 0]], "set": [[2, 0, "_"]]}]}))
	sim.start()
	for i in 2:
		sim.request_move(Vector2i.RIGHT)
	for i in 40:
		sim.tick()
	eq([sim.pos, sim.state], [Vector2i(1, 0), Sim.State.PLAYING], "stops at the edge of the new gap")


func test_shadow_repeats_your_steps_and_catches_you_turning_back() -> void:
	var data := level(["P....X"], ["shadow"], {"shadow": 3})
	var sim := Sim.new(data)
	play(sim, "rr")
	eq(sim.shadow_cell(), null, "not here yet")
	play(sim, "r")
	eq(sim.shadow_cell(), Vector2i.ZERO, "arrives where you started")
	var log := play(sim, "ll")
	eq(log[-1].reason, "caught", "walked through each other")
	sim.reset()
	play(sim, "rrrrr")
	eq(sim.state, Sim.State.COMPLETED, "going forward is safe")


func test_bad_new_tricks_say_what_is_wrong() -> void:
	var cases := {
		"changes nothing": [{"id": "a", "at": [[1, 0]]}],
		"outside the map": [{"id": "a", "at": [[9, 0]], "exit_to": [2, 0]}],
		"cannot change (1, 0)": [{"id": "a", "at": [[1, 0]], "set": [[1, 0, "_"]]}],
		"not above it": [{"id": "a", "after": "b", "at": [[1, 0]], "exit_to": [2, 0]}],
		"can only set": [{"id": "a", "at": [[1, 0]], "set": [[2, 0, "X"]]}],
	}
	for needle in cases:
		var d := level(["P..X"], ["rewrites"], {"rewrites": cases[needle]})
		ok(needle in "; ".join(d.errors), "error mentions '%s': %s" % [needle, d.errors])
	ok("2 to 8" in "; ".join(level(["PX"], ["shadow"], {"shadow": 1}).errors), "shadow range")
	ok("appear together" in "; ".join(level(["PCX"]).errors), "cracked floor needs its mechanic")


# --- spikes, beams, ice, doors, a twin ---

func test_ice_carries_you_until_something_stops_you() -> void:
	var sim := Sim.new(level(["PII.X", "#####"], ["ice"]))
	var log := play(sim, "r")
	eq([sim.pos, sim.moves, log[0].slid], [Vector2i(3, 0), 1, 2], "one move, three cells")
	sim = Sim.new(level(["PI#X", "...."], ["ice"]))
	play(sim, "r")
	eq(sim.pos, Vector2i(1, 0), "a wall stops you on the ice")
	sim = Sim.new(level(["PI_X"], ["ice"]))
	log = play(sim, "r")
	eq([log[-1].reason, sim.pos], ["fell", Vector2i(2, 0)], "a gap does not")
	sim = Sim.new(level(["PIX", ".S."], ["ice", "conditional_exit"]))
	play(sim, "r")
	eq([sim.pos, sim.state], [Vector2i(1, 0), Sim.State.PLAYING], "a shut exit stops you")


func test_doors_lead_round_their_ring() -> void:
	var sim := Sim.new(level(["PDDDX"], ["doors"], {"doors": [[[1, 0], [3, 0], [2, 0]]]}))
	var log := play(sim, "r")
	eq([types(log), sim.pos, sim.moves], [["moved", "warped"], Vector2i(3, 0), 1], "first door")
	play(sim, "l")
	eq(sim.pos, Vector2i(1, 0), "the last leads to the first")


func test_spikes_come_up_every_third_step() -> void:
	for tile in ["1", "2", "3"]:
		var sim := Sim.new(level(["P.", tile + "X"], ["spikes"]))
		var log := play(sim, "d")
		eq(log[-1].get("reason", ""), "spiked" if tile == "1" else "", "tile %s on step one" % tile)
	var sim := Sim.new(level(["P..3X"], ["spikes"]))
	eq(sim.spike_in("3"), 0, "out at the start")
	var log := play(sim, "rrr")
	eq(log[-1].get("reason", ""), "spiked", "and on step three")
	sim.reset()
	play(sim, "lll")
	eq(sim.spike_in("3"), 0, "bumps are not steps")


func test_beams_hit_whoever_is_in_them() -> void:
	var data := level(["P.X"], ["beams"], {"beams": [{"id": "a", "cells": [[1, 0]], "on": 0.5, "every": 2, "offset": 1}]})
	var sim := Sim.new(data)
	sim.start()
	sim.request_move(Vector2i.RIGHT)
	for i in 59:
		sim.tick()
	eq(sim.state, Sim.State.PLAYING, "safe while it is off")
	sim.tick()
	eq([sim.state, sim.events[-1].reason], [Sim.State.FAILED, "zapped"], "on after one second")
	sim.reset()
	sim.start()
	for i in 70:
		sim.tick()
	sim.request_move(Vector2i.RIGHT)
	sim.tick()
	eq(sim.events[-1].reason, "zapped", "walking into it counts too")
	ok(Solver.solve(data).solved, "the solver waits its turn")


func test_twin_moves_the_wrong_way_round() -> void:
	var sim := Sim.new(level(["P...Q", "....X"], ["twin"], {"twin": "mirror"}))
	play(sim, "r")
	eq([sim.pos, sim.twin], [Vector2i(1, 0), Vector2i(3, 0)], "mirrored")
	var log := play(sim, "r")
	eq(log[-1].reason, "met", "both to the middle")
	sim = Sim.new(level(["P..", "..Q", "X.."], ["twin"], {"twin": "opposite"}))
	play(sim, "d")
	eq(sim.twin, Vector2i(2, 0), "up when you go down")
	sim = Sim.new(level(["P..X", "._Q."], ["twin"], {"twin": "mirror"}))
	log = play(sim, "r")
	eq([log[-1].reason, log[-1].cell], ["lost", Vector2i(1, 1)], "its fall is your fail")
	sim = Sim.new(level(["P.X", "#QS"], ["twin", "conditional_exit"], {"twin": "mirror"}))
	log = play(sim, "l")
	eq([types(log), sim.twin], [["blocked"], Vector2i(1, 1)], "it copies steps, not bumps")
	sim = Sim.new(level(["P..X", "SQ.."], ["twin", "conditional_exit"], {"twin": "mirror"}))
	play(sim, "rrr")
	eq(sim.state, Sim.State.COMPLETED, "it can press a switch for you")


func test_bad_newer_tricks_say_what_is_wrong() -> void:
	var cases := {
		"leads nowhere": level(["PDX"], ["doors"]),
		"two doors or more": level(["PDX"], ["doors"], {"doors": [[[1, 0]]]}),
		"not a 'D'": level(["P.DX"], ["doors"], {"doors": [[[1, 0], [2, 0]]]}),
		"used twice": level(["PDDX"], ["doors"], {"doors": [[[1, 0], [2, 0]], [[1, 0], [2, 0]]]}),
		"off for 0.75 s": level(["P.X"], ["beams"], {"beams": [{"id": "a", "cells": [[1, 0]], "on": 1, "every": 1.5}]}),
		"cannot cross": level(["P.X"], ["beams"], {"beams": [{"id": "a", "cells": [[2, 0]], "on": 1, "every": 3}]}),
		"'mirror' or 'opposite'": level(["PQX"], ["twin"], {"twin": "shy"}),
		"only one twin": level(["PQQX"], ["twin"], {"twin": "mirror"}),
		"mechanic 'spikes'": level(["P1X"]),
		"mechanic 'ice'": level(["PX"], ["ice"]),
	}
	for needle in cases:
		ok(needle in "; ".join(cases[needle].errors), "error mentions '%s': %s" % [needle, cases[needle].errors])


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


func test_slowed_beams_leave_time_to_react() -> void:
	# Asif could not dodge the first 6-06, and three more levels had the same
	# fault. Two swipes a second, and 0.3 s clear of every beam, must be enough.
	for id in ["w06_l06", "w07_l07", "w08_l10", "w10_l03"]:
		ok(Solver.seconds_with_care(LevelData.load_id(id), 30, 18) > 0, "%s can be finished without perfect timing" % id)


# --- help -------------------------------------------------------------------

func helping(rows: Array, route: Array[Vector2i], mechanics := [], extra := {}) -> Help:
	var h := Help.new(level(rows, mechanics, extra))
	h._route = route
	h.update({"favours": 3.0, "options": [{"id": "some", "cost": 1.0}, {"id": "bogus", "cost": 0.0}]})
	return h


func test_every_level_has_a_route_and_no_route_is_left_over() -> void:
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://levels/routes.json"))
	for l in catalog().levels:
		var cells := Help.saved_route(l.id)
		ok(cells.size() >= LevelData.load_id(l.id).par, "%s has a route" % l.id)
	eq(saved.size(), catalog().levels.size(), "routes")


func test_help_waits_until_someone_is_stuck() -> void:
	var h := helping(["X..P"], [])
	eq(h.options.size(), 1, "unknown help is dropped")
	ok(not h.offered(2, 89.0, 2), "not yet")
	ok(h.offered(3, 0.0, 0), "after three fails")
	ok(h.offered(0, 90.0, 0), "after a while")
	ok(h.offered(0, 0.0, 3), "after wandering for three times par")
	ok(not Help.new(level(["X..P"])).offered(9, 900.0, 900), "never where the app offers none")


func test_marks_show_the_next_cells_until_you_leave_the_route() -> void:
	var way: Array[Vector2i] = [Vector2i(5, 0), Vector2i(4, 0), Vector2i(3, 0), Vector2i(2, 0), Vector2i(1, 0), Vector2i(0, 0)]
	var h := helping(["X.....P"], way)
	eq(h.ahead(), [] as Array[Vector2i], "nothing before it is asked for")
	h.marks = "some"
	eq(h.ahead(), way.slice(0, 2), "a third of the way")
	h.moved(way[0])
	h.moved(way[1])
	eq(h.ahead(), [] as Array[Vector2i], "and no further")
	h.moved(way[2])
	eq(h.ahead(), [] as Array[Vector2i], "nor after that")
	h.begin_attempt()
	h.marks = "all"
	eq(h.ahead(), way.slice(0, 3), "three at a time")
	h.moved(way[0])
	eq(h.ahead(), way.slice(1, 4), "they move along")
	h.moved(way[0])
	eq(h.ahead(), [] as Array[Vector2i], "gone off the route")
	h.moved(way[1])
	eq(h.ahead(), [] as Array[Vector2i], "and stay gone")
	h.begin_attempt()
	eq(h.ahead().size(), 3, "until the next attempt")


func test_nudge_is_about_what_keeps_going_wrong() -> void:
	var h := helping(["X.TP"], [], ["trapdoors"])
	var sim := Sim.new(h._level)
	h.failed({"reason": "trapdoor"}, sim, false, false)
	h.failed({"reason": "trapdoor"}, sim, false, false)
	h.failed({"reason": "fell"}, sim, false, false)
	var line := h.ask_nudge()
	ok("thin line" in line, "about trapdoors: %s" % line)
	h.failed({"reason": "fell"}, sim, false, false)
	h.failed({"reason": "fell"}, sim, false, false)
	eq(h.ask_nudge(), line, "one per level")
	ok("holes" in _nudge_for({"reason": "fell"}, false), "a plain gap")
	ok("cracked" in _nudge_for({"reason": "fell"}, true), "a hole they made themselves")
	ok("icon" in helping(["XE.P"], [], ["fake_exit"]).ask_nudge(), "no fail yet: the level's own trick")
	ok(helping(["X..P"], []).ask_nudge() != "", "there is always something to say")


func _nudge_for(event: Dictionary, broke: bool) -> String:
	var h := helping(["X._P"], [])
	h.failed(event, Sim.new(h._level), false, broke)
	return h.ask_nudge()


func test_nudges_fit_the_voice_and_cover_every_mechanic_and_fail() -> void:
	var lines: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://levels/nudges.json"))
	for l in lines.values():
		eq(l, l.to_lower(), "lowercase")
		ok(l.length() <= 46, "short enough: %s" % l)
	for id in LevelData.MECHANICS + ["fell", "trapdoor", "caught", "flattened", "shut", "spiked", "zapped", "met", "lost", "any"]:
		ok(lines.has(id), "a nudge for %s" % id)


func test_a_route_that_does_not_win_is_noticed() -> void:
	var d := level(["#X#", "._.", "...", "#P#"])
	var good: Array[Vector2i] = [Vector2i(1, 2), Vector2i(1, 1)]
	ok(not Solver.follows(d, good), "through a gap")
	var open := level(["#X#", "...", "#P#"])
	ok(Solver.follows(open, [Vector2i(1, 1), Vector2i(1, 0)] as Array[Vector2i]), "straight up")
	ok(not Solver.follows(open, [Vector2i(1, 1)] as Array[Vector2i]), "stops short")
	eq(Solver.route(open), [Vector2i(1, 1), Vector2i(1, 0)] as Array[Vector2i], "found")


func test_receipts_put_your_own_first() -> void:
	var r := RaceGame.new()
	r.room = {"you": 0, "players": [{"id": "a"}]}
	var line := func(seat: int, id: String, hits: Dictionary) -> Dictionary:
		return {"seat": seat, "id": id, "name": id, "bot": false, "hits": hits, "missed": 1, "own_goal": 0, "falls": 0}
	var told: Array = r._tell_all({"lines": [line.call(1, "b", {"0": 2, "2": 5}), line.call(0, "a", {}), line.call(2, "c", {"9": 1})]})
	eq(told, ["b hit you twice.", "you missed once.", "you never fell. suspicious.", "b hit c 5 times."], "receipts")
	for n: Node in [r.view, r.hud, r.panel, r.link, r]:
		n.free()


func test_a_folded_door_is_a_sign_on_its_own_side_only() -> void:
	eq(RaceGame._folded("DDD###DDD", true), "SSS###DDD", "left")
	eq(RaceGame._folded("DDD###DDD", false), "DDD###SSS", "right")


func test_a_card_answers_where_its_buttons_are_drawn() -> void:
	var p := RacePanel.new()
	p.show_card({"title": "t", "rows": [{"id": "r", "left": "x"}], "buttons": [{"id": "a", "label": "a", "half": true}, {"id": "b", "label": "b", "half": true}, {"id": "c", "label": "c"}]})
	var found := {}
	for y in range(0, 844, 10):
		for x in range(0, 390, 10):
			found[p.hit(Vector2(x, y))] = true
	eq(found.size(), 5, "every part and the outside: %s" % [found.keys()])
	p.free()


# --- skins ---

func skins() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(Skins.FILE))


## Everything is small enough to stay on the tile of whoever wears it, so it
## never covers a trap next door or the arrows above the head.
func test_skins_stay_on_their_tile() -> void:
	var data := skins()
	eq(data.slots.map(func(s: Dictionary) -> String: return s.id), Skins.SLOTS, "slots")
	for slot in Skins.SLOTS:
		var ids := {}
		for i in data[slot]:
			ok(not ids.has(i.id), "%s %s is there once" % [slot, i.id])
			ids[i.id] = true
			eq(i.name, i.name.to_lower(), "lowercase")
			ok(i.name.length() <= 26, "short enough: %s" % i.name)
			var at := Vector2.ZERO
			match slot:
				"shoes": at = Vector2(24, 45)
				"hold": at = Walker.ARMS.down[5]
				"pet": at = Vector2(20, 45) + Walker.PET_AT - Vector2(0, i.get("fly", 0.0))
			for text in i.get("parts", []) + i.get("back", []):
				var s := Skins.shape(text)
				if s.kind == "fill":
					ok(not Geometry2D.triangulate_polygon(s.points).is_empty(), "%s can be drawn: %s" % [i.id, text])
				var points: Array = [s.at - Vector2(s.r, s.r), s.at + Vector2(s.r, s.r)] if s.kind == "circle" else Array(s.points)
				for q in points:
					ok(Rect2(-10, -12, 60, 60).has_point(at + q), "%s stays on its tile: %s" % [i.id, text])


## Clothes and skin have to stand out from the floor. The dark ones have an edge.
func test_skins_can_be_seen_on_the_floor() -> void:
	var light := func(c: Color) -> float: return c.srgb_to_linear().get_luminance() + 0.05
	var data := skins()
	for slot in ["skin", "top", "bottom"]:
		for i in data[slot]:
			for c in [i.get("edge", i.get("fill")), i.get("body"), i.get("waist"), i.get("sleeves", [null])[0], i.get("legs", [null])[0]]:
				if c != null:
					ok(light.call(Color(c)) / light.call(Palette.CHARCOAL) > 1.8, "%s %s" % [i.id, c])
	for i in data.skin:
		var ratio: float = light.call(Color(i.fill)) / light.call(Color(i.get("ink", "#000000")))
		ok(maxf(ratio, 1.0 / ratio) > 4.0, "%s has a face" % i.id)


func test_looks_from_elsewhere_are_cleaned() -> void:
	eq(Skins.clean({"hat": "cone", "pet": "dragon", "wings": "big", "top": 4}), {"hat": "cone"}, "only what exists")
	eq(Skins.clean(null), {}, "nothing")
	eq(Skins.clean([1]), {}, "nonsense")
	var w := Walker.new()
	w.wear({"hat": "cone"})
	ok(w.is_tall(), "a hat sticks out")
	w.wear({})
	ok(not w.is_tall(), "and comes off")
	w.free()
