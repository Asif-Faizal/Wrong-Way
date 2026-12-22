class_name Sim
extends RefCounted
## The authoritative run state. Advances only through tick(), so the same
## actions on the same ticks always give the same result.
##
## Order inside one tick: walls move, then one queued action resolves
## (rules, collision, move, tile effect).

const MOVE_TICKS := 8
const QUEUE_LIMIT := 2

enum State { READY, PLAYING, PAUSED, COMPLETED, FAILED }

var level: LevelData
var rules := Rules.new()
var state := State.READY
var tick_count := 0
var pos := Vector2i.ZERO
var moves := 0
var wall_steps: PackedInt32Array = []
var visits := {}
## Things that happened, in order. The caller drains this after each tick.
var events: Array[Dictionary] = []

var _queue: Array[Vector2i] = []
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
	events.clear()
	_queue.clear()
	_busy_until = 0
	wall_steps.resize(level.walls.size())
	for i in level.walls.size():
		wall_steps[i] = level.walls[i]["start"]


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
	if state == State.PLAYING and _queue.size() < QUEUE_LIMIT:
		_queue.append(dir)


func tick() -> void:
	if state != State.PLAYING:
		return
	tick_count += 1
	_move_walls()
	if state == State.PLAYING and tick_count >= _busy_until and not _queue.is_empty():
		_resolve(_queue.pop_front())


func wall_cell(i: int, ahead := 0) -> Vector2i:
	var path: Array = level.walls[i]["path"]
	return path[(wall_steps[i] + ahead) % path.size()]


func wall_at(p: Vector2i) -> bool:
	for i in level.walls.size():
		if wall_cell(i) == p:
			return true
	return false


## 0 just after a wall moved, 1 just before it moves again.
func wall_phase(i: int) -> float:
	var beat: int = level.walls[i]["beat_ticks"]
	return float(tick_count % beat) / beat


func seconds() -> float:
	return float(tick_count) / LevelData.TICKS_PER_SECOND


func _move_walls() -> void:
	var moved := false
	for i in level.walls.size():
		if tick_count % int(level.walls[i]["beat_ticks"]) == 0:
			wall_steps[i] = (wall_steps[i] + 1) % level.walls[i]["path"].size()
			moved = true
	if moved:
		events.append({"type": "walls_moved"})
		if wall_at(pos):
			_fail("flattened", Vector2i.ZERO)


func _resolve(asked: Vector2i) -> void:
	var dir := rules.transform(asked)
	var to := pos + dir
	if level.at(to) == "#" or wall_at(to):
		events.append({"type": "blocked", "dir": dir})
		return
	var from := pos
	pos = to
	moves += 1
	_busy_until = tick_count + MOVE_TICKS
	events.append({"type": "moved", "from": from, "to": to, "dir": dir})
	match level.at(to):
		"_":
			_fail("fell", asked)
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


func _fail(reason: String, asked: Vector2i) -> void:
	state = State.FAILED
	_queue.clear()
	events.append({"type": "failed", "reason": reason, "cell": pos, "asked": asked})
