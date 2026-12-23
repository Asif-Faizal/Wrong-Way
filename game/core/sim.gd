class_name Sim
extends RefCounted
## The authoritative run state. Advances only through tick(), so the same
## actions on the same ticks always give the same result.
##
## Order inside one tick: walls move, passages open or shut, the maze turns,
## then at most one queued action lands (rules, collision, move, tile effect).
## Everything timed is worked out from tick_count alone.

const MOVE_TICKS := 8
const TURN_LOCK := 24  # no move lands while the maze is turning
const QUEUE_LIMIT := 2

enum State { READY, PLAYING, PAUSED, COMPLETED, FAILED }

var level: LevelData
var rules := Rules.new()
var state := State.READY
var tick_count := 0
var pos := Vector2i.ZERO
var moves := 0
var visits := {}
var pressed := {}     # switches stepped on in this attempt
var shown_until := 0  # hidden floor is visible before this tick
var exit := Vector2i.ZERO  # where the real exit is now
var tiles := {}       # cells that no longer match the level file: cell -> tile
var steps: Array[Vector2i] = []  # the last cells you stood on, newest last
var fired := {}       # rewrites that have happened
var twin := LevelData.NOBODY  # where the twin stands, if there is one
## Things that happened, in order. The caller drains this after each tick.
var events: Array[Dictionary] = []

var _queue: Array[Dictionary] = []  # {dir, due}
var _busy_until := 0


func _init(level_data: LevelData) -> void:
	level = level_data
	reset()


func reset() -> void:
	rules.reset()
	state = State.READY
	tick_count = 0
	pos = level.start
	moves = 0
	visits.clear()
	pressed.clear()
	shown_until = 0
	exit = level.exit
	tiles.clear()
	fired.clear()
	twin = level.twin_start
	steps.assign([level.start])
	events.clear()
	_queue.clear()
	_busy_until = 0


func start() -> void:
	if state == State.READY:
		state = State.PLAYING


func pause() -> bool:
	if state != State.PLAYING:
		return false
	state = State.PAUSED
	return true


func resume() -> bool:
	if state != State.PAUSED:
		return false
	state = State.PLAYING
	return true


func request_move(dir: Vector2i) -> void:
	# With lag, moves already on their way must not use up the buffer.
	var limit := QUEUE_LIMIT + ceili(float(level.delay_ticks) / MOVE_TICKS)
	if state == State.PLAYING and _queue.size() < limit:
		_queue.append({"dir": dir, "due": tick_count + level.delay_ticks})


func tick() -> void:
	if state != State.PLAYING:
		return
	tick_count += 1
	_move_walls()
	_switch_passages()
	_switch_beams()
	_turn_maze()
	if state == State.PLAYING and tick_count >= _busy_until and not _queue.is_empty() and tick_count >= _queue[0].due:
		_land(_queue.pop_front().dir)


# --- timed things, from the clock --------------------------------------------

func wall_cell(i: int, ahead := 0) -> Vector2i:
	var w := level.walls[i]
	@warning_ignore("integer_division")
	return w.path[(w.start + tick_count / int(w.beat_ticks) + ahead) % w.path.size()]


## 0 just after a wall moved, 1 just before it moves again.
func wall_phase(i: int) -> float:
	var beat: int = level.walls[i].beat_ticks
	return float(tick_count % beat) / beat


func _passage_clock(i: int) -> int:
	var p := level.passages[i]
	return posmod(tick_count - p.offset_ticks, p.every_ticks)


func passage_open(i: int) -> bool:
	return _passage_clock(i) < level.passages[i].open_ticks


## How much of the current open or shut time is left, 1 to 0.
func passage_left(i: int) -> float:
	var p := level.passages[i]
	var t := _passage_clock(i)
	if t < p.open_ticks:
		return 1.0 - float(t) / p.open_ticks
	return 1.0 - float(t - p.open_ticks) / (p.every_ticks - p.open_ticks)


func _beam_clock(i: int) -> int:
	var b := level.beams[i]
	return posmod(tick_count - b.offset_ticks, b.every_ticks)


func beam_on(i: int) -> bool:
	return _beam_clock(i) < level.beams[i].on_ticks


## How much of the current on or off time is left, 1 to 0.
func beam_left(i: int) -> float:
	var b := level.beams[i]
	var t := _beam_clock(i)
	if t < b.on_ticks:
		return 1.0 - float(t) / b.on_ticks
	return 1.0 - float(t - b.on_ticks) / (b.every_ticks - b.on_ticks)


func beam_hits(p: Vector2i) -> bool:
	for i in level.beams.size():
		if p in level.beams[i].cells and beam_on(i):
			return true
	return false


func seconds_to_turn() -> float:
	return float(level.turn_ticks - tick_count % level.turn_ticks) / LevelData.TICKS_PER_SECOND


func path_shown() -> bool:
	return tick_count < shown_until


func seconds() -> float:
	return float(tick_count) / LevelData.TICKS_PER_SECOND


## Moves the clock without playing, for the solver.
func seek(tick: int) -> void:
	tick_count = tick
	@warning_ignore("integer_division")
	rules.turns = (tick / level.turn_ticks) % 4 if level.turn_ticks > 0 else 0
	if level.turn_ticks > 0 and tick >= level.turn_ticks:
		_busy_until = tick - tick % level.turn_ticks + TURN_LOCK


# --- the maze ----------------------------------------------------------------

## The tile as it is now. The level file only says how it started.
func at(p: Vector2i) -> String:
	return tiles[p] if tiles.has(p) else level.at(p)


## Where the shadow stands, or null before it has arrived.
func shadow_cell() -> Variant:
	var i := steps.size() - 1 - level.shadow
	return steps[i] if level.shadow > 0 and i >= 0 else null


## The shadow moved when you did. It caught you if you share a cell now, or if
## you walked through each other.
func _shadow_caught() -> bool:
	var i := steps.size() - 1 - level.shadow
	if level.shadow == 0 or i < 0:
		return false
	return steps[i] == pos or (i > 0 and steps[i - 1] == pos and steps[i] == steps[-2])


func has_twin() -> bool:
	return twin != LevelData.NOBODY


## How the twin turns a direction on the screen into its own.
func twin_dir(screen: Vector2i) -> Vector2i:
	return -screen if level.twin == "opposite" or screen.x != 0 else screen


## Steps until this spike tile comes up. 0 is up now.
func spike_in(tile: String) -> int:
	return posmod(int(tile) - moves, LevelData.SPIKE_STEPS)


func _spiked(p: Vector2i) -> bool:
	return at(p) in ["1", "2", "3"] and spike_in(at(p)) == 0


func exit_locked() -> bool:
	return pressed.size() < level.switches.size()


## A moving wall or a shut passage.
func blocked_now(p: Vector2i) -> bool:
	for i in level.walls.size():
		if wall_cell(i) == p:
			return true
	for i in level.passages.size():
		if p in level.passages[i].cells and not passage_open(i):
			return true
	return false


## Moves still on their way, oldest first: [{dir, left}] with left from 1 to 0.
func pending() -> Array:
	return _queue.map(func(q: Dictionary) -> Dictionary:
		return {"dir": q.dir, "left": clampf(float(q.due - tick_count) / maxi(1, level.delay_ticks), 0.0, 1.0)})


func _move_walls() -> void:
	for w in level.walls:
		if tick_count % int(w.beat_ticks) == 0:
			events.append({"type": "walls_moved"})
			if blocked_now(pos):
				_fail("flattened", Vector2i.ZERO)
			elif has_twin() and blocked_now(twin):
				_fail("lost", Vector2i.ZERO)
			return


func _switch_passages() -> void:
	for i in level.passages.size():
		var t := _passage_clock(i)
		if t == 0 or t == level.passages[i].open_ticks:
			events.append({"type": "passage_opened" if t == 0 else "passage_shut"})
			if state == State.PLAYING and pos in level.passages[i].cells and t != 0:
				_fail("shut", Vector2i.ZERO)
			elif state == State.PLAYING and twin in level.passages[i].cells and t != 0:
				_fail("lost", Vector2i.ZERO)


func _switch_beams() -> void:
	for i in level.beams.size():
		var t := _beam_clock(i)
		if t == 0:
			events.append({"type": "beam_on"})
			if state == State.PLAYING and pos in level.beams[i].cells:
				_fail("zapped", Vector2i.ZERO)
			elif state == State.PLAYING and twin in level.beams[i].cells:
				_fail("lost", Vector2i.ZERO)


func _turn_maze() -> void:
	if level.turn_ticks > 0 and tick_count % level.turn_ticks == 0 and state == State.PLAYING:
		rules.turns = (rules.turns + 1) % 4
		_busy_until = maxi(_busy_until, tick_count + TURN_LOCK)
		events.append({"type": "turned", "turns": rules.turns})


func _land(asked: Vector2i) -> void:
	var screen := rules.on_screen(asked)
	var to := pos + rules.to_maze(screen)
	if not _can_enter(to):
		events.append({"type": "blocked", "dir": screen})
		return
	if at(to) == "X" and exit_locked():
		events.append({"type": "blocked", "dir": screen, "locked": true})
		return
	var from := pos
	var path := _slide(to, rules.to_maze(screen))
	to = path[-1]
	pos = to
	moves += 1
	_busy_until = tick_count + MOVE_TICKS
	events.append({"type": "moved", "from": from, "to": to, "dir": screen, "slid": path.size() - 1, "path": path})
	if at(from) == "C":
		tiles[from] = "_"
		events.append({"type": "crumbled", "cell": from})
	if at(to) == "D":
		pos = level.doors[to]
		events.append({"type": "warped", "from": to, "to": pos})
		to = pos
	if level.shadow > 0:
		steps.append(to)
		if steps.size() > level.shadow + 2:
			steps.pop_front()
		if at(to) != "X" and _shadow_caught():
			_fail("caught", asked)
			return
	for p in path:
		if beam_hits(p) or beam_hits(to):
			_fail("zapped", asked)
			return
	match at(to):
		"1", "2", "3":
			if _spiked(to):
				_fail("spiked", asked)
		"_":
			_fail("fell", asked)
		"T":
			_fail("trapdoor", asked)
		"X":
			state = State.COMPLETED
			_queue.clear()
			events.append({"type": "completed"})
		"E":
			visits[to] = visits.get(to, 0) + 1
			events.append({"type": "fake_exit", "cell": to, "visit": visits[to]})
		"R":
			rules.toggle_reverse()
			events.append({"type": "rule_changed", "rule": "reverse_controls", "active": rules.reversed})
		"V":
			shown_until = tick_count + level.show_ticks
			events.append({"type": "path_shown"})
		"S":
			_press(to)
	if state == State.PLAYING and has_twin():
		_move_twin(from, screen, asked)
	if state == State.PLAYING:
		_rewrite()


func _press(cell: Vector2i) -> void:
	if not pressed.has(cell):
		pressed[cell] = true
		events.append({"type": "switch_pressed", "cell": cell, "left": level.switches.size() - pressed.size()})


func _can_enter(p: Vector2i) -> bool:
	return at(p) != "#" and not blocked_now(p)


## Every cell crossed from `to` on. Ice carries you on until something else is
## underfoot or something is in the way.
func _slide(to: Vector2i, dir: Vector2i, exit_shut := exit_locked()) -> Array[Vector2i]:
	var path: Array[Vector2i] = [to]
	while at(path[-1]) == "I":
		var next := path[-1] + dir
		if not _can_enter(next) or (at(next) == "X" and exit_shut):
			break
		path.append(next)
	return path


## The twin moves when you do, never when you bump. Walls and the exit stop it.
## Everything that can hurt you can hurt it, and losing it is a fail.
func _move_twin(you_from: Vector2i, screen: Vector2i, asked: Vector2i) -> void:
	var from := twin
	var way := twin_dir(screen)
	var dir := rules.to_maze(way)
	var path: Array[Vector2i] = []
	if not _can_enter(from + dir) or at(from + dir) == "X":
		events.append({"type": "twin_blocked", "dir": way})
	else:
		path = _slide(from + dir, dir, true)
		twin = path[-1]
		events.append({"type": "twin_moved", "from": from, "to": twin, "dir": way})
		if at(from) == "C":
			tiles[from] = "_"
			events.append({"type": "crumbled", "cell": from})
		if at(twin) == "D":
			var door := twin
			twin = level.doors[door]
			events.append({"type": "twin_warped", "from": door, "to": twin})
	if twin == pos or (twin == you_from and pos == from):
		_fail("met", asked)
	elif at(twin) in ["_", "T"] or _spiked(twin) or beam_hits(twin) or path.any(beam_hits):
		_fail("lost", asked)
	elif at(twin) == "S":
		_press(twin)


## The maze changes itself. Never the cell under the player, and swipes made
## before the change are dropped, so nobody falls into a hole they had no
## chance to see. With lag they still land: that is what lag means.
func _rewrite() -> void:
	var before := fired.duplicate()
	for r in level.rewrites:
		if fired.has(r.id) or not pos in r.at or (r.after != "" and not before.has(r.after)):
			continue
		fired[r.id] = true
		var changed: Array[Vector2i] = []
		var from := exit
		if r.exit_to != null and r.exit_to != exit:
			tiles[exit] = r.exit_leaves
			exit = r.exit_to
			tiles[exit] = "X"
		for cell in r.set:
			if cell != exit and cell != pos and cell != twin:
				tiles[cell] = r.set[cell]
				changed.append(cell)
		if level.delay_ticks == 0:
			_queue.clear()
		events.append({"type": "rewritten", "id": r.id, "cells": changed, "exit_from": from, "exit_moved": from != exit, "line": r.line})


func _fail(reason: String, asked: Vector2i) -> void:
	state = State.FAILED
	_queue.clear()
	events.append({"type": "failed", "reason": reason, "cell": twin if reason == "lost" else pos, "asked": asked})
