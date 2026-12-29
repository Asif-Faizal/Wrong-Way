extends Node2D
## A race on one phone. The page around it (race/shell.html) owns the
## connection and the lobby, and passes race messages in and out as text.
##
## Your own steps show at once and are corrected if the server disagrees.
## Everyone else is shown where the server says.

const SWIPE := 24.0
const FALLS := {
	"fell": ["the floor was not there.", "that was a gap."],
	"trapdoor": ["it looked like floor.", "trapdoor."],
	"zapped": ["the laser was on a clock.", "that was a laser."],
}

var course: Course
var view := CourseView.new()
var hud := RaceHud.new()
var walkers: Array[Walker] = []
var tags: Array[Label] = []
var names: Array = []
var you := -1
var state: Array = []       # the last thing the server said about everyone
var cells: Array[Vector2i] = []  # where each walker is shown
var pending: Array = []     # swipes without an answer yet: {q, dir}
var end_at := 0

var _to_js: JavaScriptObject
var _from_js: JavaScriptObject
var _seq := 0
var _ahead := 0.0  # server tick minus our clock
var _heard := false
var _camera := 0.0
var _touch := -1
var _anchor := Vector2.ZERO
var _last_dir := ""
var _button := -1
var _aim_dir := "u"
var _players := {}


func _ready() -> void:
	add_child(view)
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(hud)
	for s in ["step", "bonk", "fall", "gate", "door", "click", "zap", "win", "thud", "beat", "spike", "crack"]:
		var p := AudioStreamPlayer.new()
		p.stream = load("res://assets/sfx/%s.wav" % s)
		p.volume_db = -8.0
		add_child(p)
		_players[s] = p
	if OS.has_feature("web"):
		_to_js = JavaScriptBridge.get_interface("raceLink")
		_from_js = JavaScriptBridge.create_callback(func(args: Array) -> void: receive(str(args[0])))
		_to_js.attach(_from_js)


func _say(m: Dictionary) -> void:
	if _to_js != null:
		_to_js.send(JSON.stringify(m))


func _sound(s: String) -> void:
	_players[s].play()


func now() -> float:
	return 0.0 if hud.big != "" else Time.get_ticks_msec() * 0.06 + _ahead  # still counting down


# --- what the server says ---------------------------------------------------------

func receive(text: String) -> void:
	var m: Variant = JSON.parse_string(text)
	if not m is Dictionary:
		return
	match m.get("t"):
		"track":
			_begin(m)
		"count":
			hud.big = str(int(m.n)) if m.n > 0 else ""
			_sound("beat")
		"s":
			if course != null:
				_snapshot(m)


func _begin(m: Dictionary) -> void:
	for w in walkers:
		w.queue_free()
	for t in tags:
		t.queue_free()
	walkers.clear()
	tags.clear()
	cells.clear()
	pending.clear()
	course = Course.new()
	course.read(m)
	view.course = course
	view.broke.clear()
	view.flying.clear()
	names = m.names
	you = int(m.you)
	state = m.s.p
	end_at = int(m.s.end)
	if you >= 0:  # after a reload, carry on counting where we were
		_seq = maxi(_seq, int(state[you][3]))
	_heard = false
	_drop_touch()
	hud.banner_left = 0.0
	hud.big = "3" if m.s.n == 0 else ""
	hud.line = "one of you is about to be first."
	for i in names.size():
		var w := Walker.new()
		w.outfit = i
		view.add_child(w)
		walkers.append(w)
		var tag := Label.new()
		tag.text = "you" if i == you else str(names[i])
		tag.add_theme_font_override("font", Palette.bold)
		tag.add_theme_font_size_override("font_size", 12)
		tag.add_theme_color_override("font_color", Palette.WHITE if i == you else Palette.SILVER)
		tag.add_theme_color_override("font_outline_color", Palette.BLACK)
		tag.add_theme_constant_override("outline_size", 6)
		view.add_child(tag)
		tags.append(tag)
		cells.append(_cell_of(i))
	_layout()
	for i in walkers.size():
		walkers[i].place(view.feet(cells[i]))
	_camera = view.mid(Vector2(cells[_watched()])).y
	_clock_from(m.s.n)


func _cell_of(i: int) -> Vector2i:
	return Vector2i(int(state[i][0]), int(state[i][1]))


func _clock_from(tick: float) -> void:
	var off := tick - Time.get_ticks_msec() * 0.06
	_ahead = off if not _heard or absf(off - _ahead) > 12.0 else lerpf(_ahead, off, 0.1)
	_heard = true


func _snapshot(m: Dictionary) -> void:
	_clock_from(m.n)
	if m.n > 0:
		hud.big = ""
	state = m.p
	end_at = int(m.end)
	for e in m.e if m.e != null else []:
		_event(e)
	if you >= 0:
		var ack := int(state[you][3])
		pending = pending.filter(func(s: Dictionary) -> bool: return s.q > ack)
	for i in walkers.size():
		_show(i)
	hud.held = state[you][7] if you >= 0 else []
	if _button >= hud.held.size():
		_drop_touch()


## Moves a walker to where its player is now.
func _show(i: int) -> void:
	var to := _cell_of(i)
	if i == you and _running(i) and state[i][5] != "lag":
		to = course.guess(to, pending.map(func(s: Dictionary) -> String: return s.dir), state[i][5] == "reverse", _solid(), now())
	if to == cells[i]:
		return
	var far := Vector2(to - cells[i]).length()
	cells[i] = to
	if far <= 2.5:
		walkers[i].hop(view.feet(to), i == you and not pending.is_empty())
		if i == you:
			_sound("step")
	else:
		walkers[i].place(view.feet(to))


func _running(i: int) -> bool:
	return int(state[i][2]) == 0


func _solid() -> Dictionary:
	var out := {}
	for j in state.size():
		if j != you and _running(j) and now() >= state[j][4]:
			out[_cell_of(j)] = true
	return out if you < 0 or now() >= state[you][4] else {}


func _event(e: Dictionary) -> void:
	var i := int(e.i)
	var by := int(e.by)
	var c := Vector2i(int(e.x), int(e.y))
	var me := i == you and i >= 0
	match e.k:
		"bonk":
			walkers[i].bump(Vector2i(signi(c.x - cells[i].x), 0))
			if me:
				_sound("bonk")
		"shoved":
			if me:
				pending.clear()
				_tell("shoved by %s." % names[by])
				_sound("thud")
		"crumble":
			course.put(c, "_")
			view.broke[c] = now()
			if me:
				_sound("crack")
		"fall":
			if e.w == "trapdoor":
				course.put(c, "O")
			_land(i, c)
			walkers[i].play_after_hop("dizzy" if e.w == "zapped" else "fall")
			if me:
				pending.clear()
				_sound("zap" if e.w == "zapped" else "fall")
				hud.line = FALLS[e.w].pick_random() if by < 0 or by == you else "that was %s." % names[by]
		"dropin":
			walkers[i].play_after_hop("fall")
			if me:
				pending.clear()
				hud.line = "we got bored waiting."
		"back":
			cells[i] = c
			walkers[i].place(view.feet(c))
			walkers[i].play("spawn")
			if me:
				pending.clear()
		"pick":
			course.boxes[c] = int(e.n)
			if me:
				_sound("click")
		"throw":
			view.flying[int(e.n)] = {"from": c, "dir": Course.DIRS[e.d], "power": e.w, "start": now()}
			walkers[i].play_after_hop("smug")
		"landed":
			view.flying.erase(int(e.n))
		"dud":
			course.duds[c] = 0
			if by == you:
				hud.line = "missed. it is still there, though."
		"stepped":
			course.duds.erase(c)
			if me and by == you:
				hud.line = "that one was yours."
		"hit":
			if by == you and not me:
				hud.line = "got %s." % names[i]
				_sound("spike")
			if me:
				_tell("%s. from %s." % [RaceHud.NAMES[e.w], "you" if by == you else names[by]])
				_sound("thud")
			walkers[i].play_after_hop("stare")
		"trade":
			_land(i, c)
			if me:
				pending.clear()
				_sound("door")
		"wall":
			course.walls[c] = int(e.n)
		"reached":
			course.gates[c.y] = int(e.n)
			hud.line = "you found a door. it is shut." if me else "%s found a door." % names[i]
		"gate":
			_sound("gate")
			hud.line = "it is open."
		"finish":
			walkers[i].play_after_hop("win")
			if me:
				pending.clear()
				_sound("win")
				hud.line = "you got out. now you wait."
			elif i >= 0:
				hud.line = "%s got out." % names[i]


## Puts a walker on a cell even if later news in the same message moves it on.
func _land(i: int, c: Vector2i) -> void:
	if cells[i] != c:
		var far := Vector2(c - cells[i]).length()
		cells[i] = c
		if far <= 2.5:
			walkers[i].hop(view.feet(c), false)
		else:
			walkers[i].place(view.feet(c))


func _tell(s: String) -> void:
	hud.banner = s
	hud.banner_left = 2.2


# --- every frame ----------------------------------------------------------------------

func _layout() -> void:
	var size := get_viewport_rect().size
	var cell := minf((size.x - 16.0) / Course.COLS, size.y / 15.0)
	hud.size = size
	if not is_equal_approx(view.cell, cell):
		view.cell = cell
		for i in walkers.size():
			walkers[i].place(view.feet(cells[i]))
	view.position.x = roundf((size.x - 16.0 - cell * Course.COLS) / 2.0)


## Once you are out, watch whoever is still running in front.
func _watched() -> int:
	if you >= 0 and int(state[you][2]) != 2:
		return you
	var best := maxi(you, 0)
	for i in state.size():
		if _running(i) and (not _running(best) or state[i][1] > state[best][1]):
			best = i
	return best


func _process(delta: float) -> void:
	if course == null:
		return
	_layout()
	var t := now()
	var size := hud.size
	_camera = lerpf(_camera, view.mid(Vector2(cells[_watched()])).y, 1.0 - exp(-delta * 9.0))
	view.position.y = size.y * 0.6 - _camera
	view.tick = t
	view.from_row = int(-(size.y - view.position.y) / view.cell) - 1
	view.to_row = int(view.position.y / view.cell) + 1
	view.aim = {"from": cells[you], "dir": Course.DIRS[_aim_dir]} if _button >= 0 else {}
	view.queue_redraw()
	for i in walkers.size():
		var w := walkers[i]
		w.cell = view.cell
		var blinking: bool = _running(i) and t < state[i][4]
		w.modulate.a = 0.25 if blinking and fmod(t, 16.0) < 8.0 else 1.0
		if state[i][5] == "reverse" and w.pose == "idle":
			w.play("dizzy")
		w.z_index = 1 if i == you else 0
		if i == you:
			w.coming = pending.map(func(s: Dictionary) -> Dictionary:
				return {"dir": Course.DIRS[s.dir] * Vector2i(1, -1), "left": clampf((s.at + 30.0 - t) / 30.0, 0.0, 1.0)}) if state[i][5] == "lag" else []
		tags[i].visible = int(state[i][2]) == 0
		tags[i].position = w.position + Vector2(-tags[i].size.x / 2.0, -view.cell * (1.5 if w.outfit in [1, 5] else 1.32))
	_hud(delta, t)


func _hud(delta: float, t: float) -> void:
	hud.banner_left = maxf(0.0, hud.banner_left - delta)
	hud.pressed = _button
	hud.place = 0
	hud.marks.clear()
	for i in state.size():
		var out := int(state[i][2]) == 2
		hud.marks.append([1.0 if out else float(state[i][1]) / course.rows.size(), i == you])
		if you >= 0 and i != you and int(state[you][2]) != 2 and (out or state[i][1] > state[you][1]):
			hud.place += 1
	hud.marks.sort_custom(func(a: Array, b: Array) -> bool: return not a[1] and b[1])
	var secs := maxi(0, int(t / 60.0))
	hud.clock = "%d:%02d" % [secs / 60, secs % 60]
	if end_at > 0:
		hud.clock = "%d left" % maxi(0, ceili((end_at - t) / 60.0))
	hud.queue_redraw()


# --- input ------------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if course == null or you < 0:
		return
	if event is InputEventScreenTouch:
		if event.pressed and _touch == -1:
			_touch = event.index
			_anchor = event.position
			_last_dir = ""
			_aim_dir = "u"
			_button = hud.button_at(event.position)
			if _button >= hud.held.size():
				_button = -1
		elif not event.pressed and event.index == _touch:
			if _button >= 0:
				_throw(_button, _aim_dir)
			_drop_touch()
	elif event is InputEventScreenDrag and event.index == _touch:
		_drag(event.position)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_UP: _swipe("u")
			KEY_DOWN: _swipe("d")
			KEY_LEFT: _swipe("l")
			KEY_RIGHT: _swipe("r")
			KEY_1, KEY_2: _throw(event.keycode - KEY_1, "u")


## The levels do the same: a swipe fires as soon as it is long enough, and only
## a new direction fires again without lifting the finger.
func _drag(at: Vector2) -> void:
	var d := at - _anchor
	if d.length() < SWIPE:
		return
	var dir := ("r" if d.x > 0 else "l") if absf(d.x) > absf(d.y) else ("d" if d.y > 0 else "u")
	if _button >= 0:
		_aim_dir = dir  # from where the finger went down, so it can be changed
		return
	_anchor = at
	if dir != _last_dir:
		_last_dir = dir
		_swipe(dir)


func _drop_touch() -> void:
	_touch = -1
	_button = -1


func _swipe(dir: String) -> void:
	if not _running(you):
		return
	_seq += 1
	pending.append({"q": _seq, "dir": dir, "at": now()})
	_say({"t": "swipe", "d": dir, "q": _seq})
	_show(you)


func _throw(slot: int, dir: String) -> void:
	if slot < hud.held.size() and _running(you):
		_say({"t": "throw", "s": slot, "d": dir})
