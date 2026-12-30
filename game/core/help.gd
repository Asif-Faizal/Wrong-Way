class_name Help
extends RefCounted
## Help for whoever is stuck in the level that is open: when to offer it, what
## to say, and which cells to mark. It never lies, and it cannot change the
## board. What help costs, and who can pay, is the app's business.

const AFTER_FAILS := 3
const AFTER_SECONDS := 90.0
const AFTER_PARS := 3
## Marks on the board at once.
const AHEAD := 3
const NAMES := {"some": "some of the way", "all": "all of the way", "skip": "skip this level"}

static var _data: Dictionary = {}

## False where there is none, such as in the lab.
var allowed := false
var favours := 0
var options: Array = []  # [{id, cost}], as the app sent them
var marks := ""          # "", "some" or "all": how much of the route is shown
var nudge := ""          # the line given, once asked for
var used: Array[String] = []

var _level: LevelData
var _route: Array[Vector2i] = []
var _at := 0
var _lost := false
var _causes := {}  # what went wrong -> how often
var _latest := ""


func _init(level: LevelData) -> void:
	_level = level
	_route = saved_route(level.id)


static func saved_route(level_id: String) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for c in _file("routes").get(level_id, []):
		cells.append(Vector2i(int(c[0]), int(c[1])))
	return cells


static func _file(what: String) -> Dictionary:
	if not _data.has(what):
		_data[what] = JSON.parse_string(FileAccess.get_file_as_string("res://levels/%s.json" % what))
	return _data[what]


## Takes what the app says about the balance. Anything odd means no help.
func update(from: Variant) -> void:
	if not from is Dictionary or not from.get("favours") is float or not from.get("options") is Array:
		return
	allowed = true
	favours = int(from.favours)
	options = from.options.filter(func(o: Variant) -> bool:
		return o is Dictionary and NAMES.has(o.get("id")) and o.get("cost") is float)
	marks = from.marks if from.get("marks") in ["some", "all"] else ""


func offered(fails: int, seconds: float, moves: int) -> bool:
	return allowed and (marks != "" or nudge != "" or fails >= AFTER_FAILS or seconds >= AFTER_SECONDS or moves >= AFTER_PARS * _level.par)


# --- the route ---------------------------------------------------------------

func begin_attempt() -> void:
	_at = 0
	_lost = false


## Call for every move. Off the route, the marks are gone until the next attempt.
func moved(to: Vector2i) -> void:
	if _at < _route.size() and _route[_at] == to:
		_at += 1
	else:
		_lost = true


## The next cells to go to, nearest first.
func ahead() -> Array[Vector2i]:
	if marks == "" or _lost:
		return []
	var last := _route.size() if marks == "all" else ceili(_route.size() / 3.0)
	return _route.slice(_at, mini(_at + AHEAD, last)) if _at < last else ([] as Array[Vector2i])


# --- the nudge ---------------------------------------------------------------

## `broke`: they fell through floor they had cracked themselves.
func failed(event: Dictionary, sim: Sim, slid: bool, broke: bool) -> void:
	_latest = _cause(event.reason, sim, slid, broke)
	_causes[_latest] = _causes.get(_latest, 0) + 1


func _cause(reason: String, sim: Sim, slid: bool, broke: bool) -> String:
	if reason != "fell":
		return reason
	if broke:
		return "crumbling_floor"
	if slid:
		return "ice"
	if not sim.fired.is_empty():
		return "rewrites"
	if sim.rules.reversed:
		return "reverse_controls"
	for m in ["invisible_path", "delayed_movement", "rotating_maze"]:
		if m in _level.mechanics:
			return m
	return "fell"


## One true line about what keeps going wrong, or about the level's own trick
## for someone who has not failed.
func ask_nudge() -> String:
	var lines := _file("nudges")
	if nudge == "":
		var worst := _latest
		for cause in _causes:
			if _causes[cause] > _causes[worst]:
				worst = cause
		if worst == "":
			for m in lines:
				if m in _level.mechanics:
					worst = m
					break
		nudge = lines.get(worst, lines.any)
		used.append("nudge")
	return nudge
