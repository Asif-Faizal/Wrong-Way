class_name RaceGame
extends Node2D
## A room on one phone: the lobby, the race and the results. The app hands over
## an address and a ticket, and this holds the connection itself.
##
## Your own steps show at once and are corrected if the server disagrees.
## Everyone else is shown where the server says.

## For the app: leaving, inviting, friends. {action, ...}
signal asked(action: Dictionary)

const SWIPE := 24.0
const FALLS := {
	"fell": ["the floor was not there.", "that was a gap."],
	"trapdoor": ["it looked like floor.", "trapdoor."],
	"zapped": ["the laser was on a clock.", "that was a laser."],
}
## The server only knows their numbers.
const LINES := ["sorry.", "not sorry.", "that was the wrong way.", "hurry up.", "that was you.", "good throw.", "i saw that.", "again."]
const SAID_FOR := 2.6

## Set by whoever opens the race.
var sound := func(_id: String) -> void: pass
var buzz := func(_ms: int) -> void: pass
var covered := {"top": 0.0, "bottom": 0.0}
var reduce_motion := false
var look := {}  # what you wear, for the others to see

var course: Course
var view := CourseView.new()
var hud := RaceHud.new()
var panel := RacePanel.new()
var link := RaceLink.new()
var walkers: Array[Walker] = []
var tags: Array[Label] = []
var names: Array = []
var you := -1
var state: Array = []       # the last thing the server said about everyone
var cells: Array[Vector2i] = []  # where each walker is shown
var pending: Array = []     # swipes without an answer yet: {q, dir}
var end_at := 0
var room := {}              # who is here, as the server last told it
var ready_seats: Array = []
var can_force := false
var friends := {}           # id: {id, name, online}, and those just asked

var _seq := 0
var _ahead := 0.0  # server tick minus our clock
var _heard := false
var _started := true
var _camera := 0.0
var _touch := -1
var _anchor := Vector2.ZERO
var _from := Vector2.ZERO
var _last_dir := ""
var _swiped := false
var _button := -1
var _pressed := ""
var _aim_dir := "u"
var _said := {}    # seat -> [text, seconds left]
var _shown_race := 0
var _open_seat := -1
var _receipts: Array = []
var _over := false


func open(url: String, ticket: String) -> void:
	link.look = look
	link.open(url, ticket)


func _ready() -> void:
	add_child(view)
	var layer := CanvasLayer.new()
	add_child(layer)
	layer.add_child(hud)
	layer.add_child(panel)
	add_child(link)
	link.heard.connect(receive)
	link.changed.connect(func(up: bool) -> void:
		hud.banner = "" if up else "connection lost. trying again."
		hud.banner_left = 0.0 if up else INF)
	link.ended.connect(_end)
	hud.line = "opening the door."
	_layout()


## From the app: [{id, name, online}].
func set_friends(list: Array) -> void:
	for f in list:
		friends[f.id] = f
	if panel.card.get("title", "") == "who else?":
		_show_invites()


## Back from the app, for example that a friend request was sent.
func note(text: String) -> void:
	_tell(text)


## Android's Back, and the leave button.
func back() -> void:
	if _over:
		asked.emit({"action": "leave"})
	elif not panel.card.is_empty():
		_press("close")
	else:
		panel.show_card({"title": "leave?", "lines": ["the others go on without you."] if room.get("state") == "race" else [], "buttons": [
			{"id": "close", "label": "stay", "primary": true}, {"id": "leave", "label": "leave the room"}]})


func _end(why: String) -> void:
	_over = true
	_drop_touch()
	panel.show_card({"title": "that was it.", "lines": _wrap(why), "buttons": [{"id": "leave", "label": "ok", "primary": true}]})


static func _wrap(text: String) -> Array:
	var out := [""]
	for word in text.split(" "):
		if out[-1].length() + word.length() > 38:
			out.append("")
		out[-1] += ("" if out[-1] == "" else " ") + word
	return out


func now() -> float:
	return Time.get_ticks_msec() * 0.06 + _ahead if _started else 0.0


# --- what the server says ---------------------------------------------------------

func receive(m: Dictionary) -> void:
	match m.get("t"):
		"room":
			_room(m)
		"track":
			_begin(m)
		"count":
			hud.big = str(int(m.n)) if m.n > 0 else ""
			if m.n > 0:
				sound.call("beat")
			elif m.n < 0:
				_tell("somebody stepped away.")
		"say":
			_said[int(m.i)] = [LINES[int(m.n)], SAID_FOR]
			sound.call("click")
		"note":
			_tell(m.say)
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
	_said.clear()
	course = Course.new()
	course.read(m)
	view.course = course
	view.lobby = m.lobby
	hud.lobby = m.lobby
	hud.place = 0
	view.broke.clear()
	view.flying.clear()
	names = m.names
	you = int(m.you)
	hud.watching = you < 0
	state = m.s.p
	end_at = int(m.s.end)
	if you >= 0:  # after a reload, carry on counting where we were
		_seq = maxi(_seq, int(state[you][3]))
	_heard = false
	_drop_touch()
	_started = m.lobby or m.n > 0
	hud.big = ""
	hud.held = []
	if not m.lobby:
		panel.show_card({})
		hud.line = "one of you is about to be first." if you >= 0 else "you watch this one. you run the next."
	for i in names.size():
		var w := Walker.new()
		w.outfit = i
		var worn: Variant = m.get("looks")
		w.wear(worn[i] if worn is Array and i < worn.size() else {})
		w.reduce_motion = reduce_motion
		view.add_child(w)
		walkers.append(w)
		var tag := Label.new()
		tag.text = "you" if i == you else str(names[i])
		tag.add_theme_font_override("font", Palette.bold)
		tag.add_theme_font_size_override("font_size", 12)
		tag.add_theme_color_override("font_color", Palette.WHITE if i == you else Palette.SILVER)
		tag.add_theme_color_override("font_outline_color", Palette.BLACK)
		tag.add_theme_constant_override("outline_size", 6)
		tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		view.add_child(tag)
		tags.append(tag)
		cells.append(_cell_of(i))
	_layout()
	for i in walkers.size():
		walkers[i].place(view.feet(cells[i]))
	_camera = view.mid(Vector2(cells[_watched()])).y
	_clock_from(m.n)
	_flags(m.s)
	_process(0.0)  # this frame's turn has passed, and it is drawn next


func _cell_of(i: int) -> Vector2i:
	return Vector2i(int(state[i][0]), int(state[i][1]))


func _clock_from(tick: float) -> void:
	var off := tick - Time.get_ticks_msec() * 0.06
	_ahead = off if not _heard or absf(off - _ahead) > 12.0 else lerpf(_ahead, off, 0.1)
	_heard = true


func _snapshot(m: Dictionary) -> void:
	_clock_from(m.n)
	if m.n > 0 and not _started:
		_started = true
		hud.big = ""
	state = m.p
	end_at = int(m.end)
	_flags(m)
	for e in m.get("e", []):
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
			sound.call("step")
	else:
		walkers[i].place(view.feet(to))


## What only the lobby has, and who sleeps.
func _flags(m: Dictionary) -> void:
	ready_seats = m.get("ready", []).map(func(i: float) -> int: return int(i))
	can_force = m.get("force", false)
	if hud.lobby:
		_status()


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
				sound.call("bonk")
		"shoved":
			if me:
				pending.clear()
				_tell("shoved by %s." % names[by])
				sound.call("thud")
				buzz.call(20)
		"crumble":
			course.put(c, "_")
			view.broke[c] = now()
			if me:
				sound.call("crack")
		"fall":
			if e.w == "trapdoor":
				course.put(c, "O")
			_land(i, c)
			walkers[i].play_after_hop("dizzy" if e.w == "zapped" else "fall")
			if me:
				pending.clear()
				sound.call("zap" if e.w == "zapped" else "fall")
				buzz.call(60)
				hud.line = FALLS[e.w].pick_random() if by < 0 or by == you else "that was %s." % names[by]
		"dropin":
			walkers[i].play_after_hop("fall")
			if me:
				pending.clear()
				hud.line = "we got bored waiting."
		"left":
			if i != you:
				hud.line = "%s left." % names[i]
		"enter":
			# The names come with the next news about the room.
			cells[i] = c
			walkers[i].place(view.feet(c))
			walkers[i].play("spawn")
			sound.call("spawn")
		"box":
			course.boxes.clear()
			course.boxes[c] = int(e.n)
		"fold":
			for y in course.rows.size():
				course.rows[y] = _folded(course.rows[y], c.x < 4)
			walkers[i].play_after_hop("stare")
			sound.call("thud")
			_tell("that was the wrong door." if me else "%s found the wrong door." % names[i])
		"back":
			cells[i] = c
			walkers[i].place(view.feet(c))
			walkers[i].play("spawn")
			if me:
				pending.clear()
		"pick":
			course.boxes[c] = int(e.n)
			if me:
				sound.call("click")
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
				sound.call("spike")
			if me:
				_tell("%s. from %s." % [RaceHud.NAMES[e.w], "you" if by == you else names[by]])
				sound.call("thud")
				buzz.call(30)
			walkers[i].play_after_hop("stare")
		"trade":
			_land(i, c)
			if me:
				pending.clear()
				sound.call("door")
		"wall":
			course.walls[c] = int(e.n)
		"reached":
			course.gates[c.y] = int(e.n)
			hud.line = "you found a door. it is shut." if me else "%s found a door." % names[i]
		"gate":
			sound.call("gate")
			hud.line = "it is open."
		"finish":
			walkers[i].play_after_hop("win")
			if me:
				pending.clear()
				sound.call("win")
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


static func _folded(row: String, left: bool) -> String:
	var a := row.substr(0, 4)
	var b := row.substr(4)
	return a.replace("D", "S") + b if left else a + b.replace("D", "S")


func _tell(s: String) -> void:
	if hud.banner_left != INF:  # a lost connection matters more
		hud.banner = s
		hud.banner_left = 2.2


# --- every frame ----------------------------------------------------------------------

func _layout() -> void:
	var size := get_viewport_rect().size
	hud.size = size
	hud.top = covered.top * size.y
	hud.bottom = covered.bottom * size.y
	if panel.size != size or panel.bottom != hud.bottom:
		panel.size = size
		panel.bottom = hud.bottom
		panel.layout()
	var cell := minf((size.x - 16.0) / Course.COLS, size.y / 15.0)
	var room_above := hud.top + 96.0
	var room_below := size.y - hud.bottom - RaceHud.FOOT - RaceHud.BAR - 8.0
	if hud.lobby and course != null:  # all of it, under the wall
		cell = minf(cell, (room_below - room_above - 100.0) / course.rows.size())
		var height := cell * course.rows.size()
		hud.wall = Rect2(0, room_above, size.x, room_below - height - room_above - 28.0)
		view.position.y = room_below
	if not is_equal_approx(view.cell, cell):
		view.cell = cell
		for i in walkers.size():
			walkers[i].place(view.feet(cells[i]))
	view.position.x = roundf((size.x - (0.0 if hud.lobby else 16.0) - cell * Course.COLS) / 2.0)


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
	if not hud.lobby:
		view.position.y = size.y * 0.6 - _camera
	view.tick = t
	view.from_row = int(-(size.y - view.position.y) / view.cell) - 1
	view.to_row = int(view.position.y / view.cell) + 1
	view.aim = {} if you < 0 else {"from": cells[you], "dir": Course.DIRS[_aim_dir]} if _button >= 0 else {}
	view.queue_redraw()
	for i in walkers.size():
		var w := walkers[i]
		w.cell = view.cell
		w.visible = int(state[i][2]) != 3
		if not w.visible:
			tags[i].visible = false
			continue
		var asleep: bool = int(state[i][8]) == 1
		if asleep and w.pose in ["idle", "bored"]:
			w.play("sit")
		elif not asleep and w.pose == "sit":
			w.play("idle")
		var blinking: bool = _running(i) and t < state[i][4]
		w.modulate.a = 0.25 if blinking and fmod(t, 16.0) < 8.0 else 1.0
		if state[i][5] == "reverse" and w.pose == "idle":
			w.play("dizzy")
		w.z_index = 1 if i == you else 0
		if i == you:
			w.coming = pending.map(func(s: Dictionary) -> Dictionary:
				return {"dir": Course.DIRS[s.dir] * Vector2i(1, -1), "left": clampf((s.at + 30.0 - t) / 30.0, 0.0, 1.0)}) if state[i][5] == "lag" else []
		if _said.has(i):
			_said[i][1] -= delta
			if _said[i][1] <= 0.0:
				_said.erase(i)
		var tag: String = "you" if i == you else str(names[i])
		if asleep:
			tag += " · zzz"
		if _said.has(i):
			tag = _said[i][0]
		if tags[i].text != tag:
			tags[i].text = tag
			_dress(tags[i], _said.has(i), Palette.WHITE if i == you else Palette.SILVER)
			tags[i].reset_size()
		tags[i].visible = int(state[i][2]) == 0 or _said.has(i)
		tags[i].position = w.position + Vector2(-tags[i].size.x / 2.0, 18.0 - tags[i].size.y - view.cell * (1.5 if w.is_tall() else 1.32))
		tags[i].position.x = clampf(tags[i].position.x, 2.0 - view.position.x, size.x - view.position.x - tags[i].size.x - 2.0)
	_hud(delta, t)


func _hud(delta: float, t: float) -> void:
	hud.banner_left = maxf(0.0, hud.banner_left - delta)
	hud.pressed = _button
	hud.place = 0
	hud.marks.clear()
	hud.pressed_bar = _pressed
	if hud.lobby:
		hud.queue_redraw()
		return
	for i in state.size():
		if int(state[i][2]) == 3:
			continue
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
	if event is InputEventScreenTouch:
		if event.pressed and _touch == -1:
			_touch = event.index
			_anchor = event.position
			_from = event.position
			_last_dir = ""
			_swiped = false
			_aim_dir = "u"
			if not panel.card.is_empty():
				_pressed = panel.hit(event.position)
				panel.held = _pressed
				panel.queue_redraw()
				return
			_pressed = hud.bar_at(event.position)
			_button = hud.button_at(event.position)
			if _button >= hud.held.size() or you < 0:
				_button = -1
		elif not event.pressed and event.index == _touch:
			var id := _pressed
			var slot := _button
			_drop_touch()
			if slot >= 0:
				_throw(slot, _aim_dir)
			elif id != "":
				if id == (panel.hit(event.position) if not panel.card.is_empty() else hud.bar_at(event.position)):
					sound.call("click")
					_press(id)
			elif not _swiped and panel.card.is_empty():
				_tapped(event.position)
	elif event is InputEventScreenDrag and event.index == _touch and _pressed == "" and panel.card.is_empty():
		_drag(event.position)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_UP: _swipe("u")
			KEY_DOWN: _swipe("d")
			KEY_LEFT: _swipe("l")
			KEY_RIGHT: _swipe("r")
			KEY_1, KEY_2: _throw(event.keycode - KEY_1, "u")
			KEY_ESCAPE: back()
			KEY_ENTER, KEY_KP_ENTER:
				for b in panel.card.get("buttons", []):
					if b.get("primary", false):
						_press(b.id)
						break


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
	_swiped = true
	if dir != _last_dir:
		_last_dir = dir
		_swipe(dir)


func _drop_touch() -> void:
	_touch = -1
	_button = -1
	_pressed = ""
	panel.held = ""
	panel.queue_redraw()


func _swipe(dir: String) -> void:
	if course == null or you < 0 or not panel.card.is_empty() or not _started or not link.up or not _running(you):
		return
	_seq += 1
	pending.append({"q": _seq, "dir": dir, "at": now()})
	link.say({"t": "swipe", "d": dir, "q": _seq})
	_show(you)


func _throw(slot: int, dir: String) -> void:
	if you >= 0 and slot < hud.held.size() and _running(you):
		link.say({"t": "throw", "s": slot, "d": dir})


# --- the room: who is here, the wall, the cards --------------------------------------

func _room(m: Dictionary) -> void:
	room = m
	hud.code = m.code
	hud.score = m.players.map(func(p: Dictionary) -> Array: return [p.name, int(p.points)])
	for p in m.players:
		if p.seat >= 0 and hud.lobby and int(p.seat) < names.size():
			names[int(p.seat)] = p.name
			var worn := Skins.clean(p.get("look"))
			if walkers[int(p.seat)].look != worn:
				walkers[int(p.seat)].wear(worn)
	hud.bar = [{"id": "say", "label": "say"}]
	if m.state != "race":
		hud.bar += [{"id": "players", "label": "players"}]
		if _hosting():
			hud.bar += [{"id": "host", "label": "host"}]
	hud.bar += [{"id": "back", "label": "leave"}]
	_receipts = _tell_all(m.results) if m.results != null else _receipts
	hud.receipt = _receipts[0] if not _receipts.is_empty() else ""
	if m.results != null and m.state == "lobby" and _shown_race != int(m.races):
		_shown_race = int(m.races)
		_drop_touch()
		_show_results()
	elif _open_seat == -2:
		_show_host()
	if hud.lobby:
		_status()


func _me() -> Dictionary:
	return room.players[int(room.you)] if room.has("players") else {}


func _hosting() -> bool:
	return room.get("host", -1) == room.get("you", -2)


func _status() -> void:
	if not room.has("players"):
		return
	var awake: Array = room.players.filter(func(p: Dictionary) -> bool: return p.here and not p.bot)
	var slow: Array = awake.filter(func(p: Dictionary) -> bool: return not int(p.seat) in ready_seats)
	if room.players.size() < 2:
		hud.line = "a race needs two. invite someone, or add a bot under host."
	elif slow.is_empty():
		hud.line = "everyone is ready. do not move."
	elif slow.size() == awake.size():
		hud.line = "two doors up there. stand at the one that is a door."
	elif can_force and _hosting():
		hud.line = "waiting for %s. you can start anyway, under host." % slow[0].name
	else:
		hud.line = "waiting for %s." % ("you" if you >= 0 and slow.any(func(p: Dictionary) -> bool: return int(p.seat) == you) else slow[0].name)


func _press(id: String) -> void:
	_open_seat = -1
	match id:
		"close":
			panel.show_card({})
		"back":
			back()
		"leave":
			asked.emit({"action": "leave"})
		"invite":
			_show_invites()
		"link":
			asked.emit({"action": "share", "text": "race me. it will not be fair.\n%s" % room.link})
		"share":
			asked.emit({"action": "share", "text": _boast()})
		"again":
			panel.show_card({})
			link.say({"t": "again"})
		"say":
			panel.show_card({"title": "say", "buttons": range(LINES.size()).map(func(i: int) -> Dictionary: return {"id": "say_%d" % i, "label": LINES[i], "half": true})
				+ [{"id": "close", "label": "nothing"}]})
		"players":
			panel.show_card({"title": "players", "rows": room.players.map(func(p: Dictionary) -> Dictionary: return {
				"id": "seat_%d" % p.seat if p.id != _me().id else "", "left": p.name, "right": "you" if p.id == _me().id else "bot" if p.bot else "asleep" if not p.here else ""}),
				"buttons": [{"id": "close", "label": "back", "primary": true}]})
		"host":
			_show_host()
		"polite", "normal", "rude":
			link.say({"t": "mischief", "mischief": id})
			_open_seat = -2
		"more", "fewer":
			link.say({"t": "bot", "n": 1 if id == "more" else -1})
			_open_seat = -2
		"go":
			link.say({"t": "go"})
			panel.show_card({})
		_:
			_press_about(id)


func _press_about(id: String) -> void:
	var what := id.get_slice("_", 0)
	var n := int(id.get_slice("_", 1))
	if what == "friend":
		var id_of := id.trim_prefix("friend_")
		friends[id_of].asked = true
		asked.emit({"action": "invite", "player_id": id_of, "name": friends[id_of].name, "code": room.code})
		_show_invites()
		return
	if what == "say":
		link.say({"t": "say", "n": n})
		panel.show_card({})
		return
	var p := _who(n)
	if p.is_empty():
		panel.show_card({})
		return
	match what:
		"seat":
			_show_player(p)
			return
		"kick":
			link.say({"t": "kick", "i": n})
		"add":
			friends[p.id] = {"id": p.id, "name": p.name, "online": false}
			asked.emit({"action": "add_friend", "player_id": p.id, "name": p.name})
			if room.get("results") != null and panel.card.get("title", "") == _headline():
				_show_results()
				return
		"block", "report":
			asked.emit({"action": what, "player_id": p.id, "name": p.name})
	panel.show_card({})


## Friends with the game open right now, and a link for everybody else.
func _show_invites() -> void:
	if not room.has("players"):
		return
	var here: Array = room.players.map(func(p: Dictionary) -> String: return p.id)
	var rows := []
	for f: Dictionary in friends.values():
		if f.online and not f.id in here and rows.size() < 6:
			var sent: bool = f.get("asked", false)
			rows.append({"id": "" if sent else "friend_%s" % f.id, "plus": not sent, "left": f.name, "right": "asked" if sent else "online"})
	panel.show_card({"title": "who else?", "rows": rows, "lines": ["the code is %s." % room.code] + (["none of your friends are online."] if rows.is_empty() else []), "buttons": [
		{"id": "link", "label": "send a link", "primary": true}, {"id": "close", "label": "back"}]})


## Somebody in the room, or in the last results.
func _who(seat: int) -> Dictionary:
	for p in room.get("players", []):
		if int(p.seat) == seat:
			return p
	if room.get("results") != null:
		for p in room.results.lines:
			if int(p.seat) == seat:
				return p
	return {}


func _tapped(at: Vector2) -> void:
	if not hud.lobby or course == null:
		return
	for i in walkers.size():
		if i != you and walkers[i].visible and (walkers[i].global_position - Vector2(0, view.cell * 0.5)).distance_to(at) < view.cell * 0.8:
			_press("seat_%d" % i)
			return


func _show_player(p: Dictionary) -> void:
	var buttons := []
	if not p.bot:
		if not friends.has(p.id):
			buttons.append({"id": "add_%d" % p.seat, "label": "add as a friend", "primary": true})
		buttons += [{"id": "report_%d" % p.seat, "label": "report the name", "half": true}, {"id": "block_%d" % p.seat, "label": "block", "half": true}]
	if _hosting() and room.state != "race":
		buttons.append({"id": "kick_%d" % p.seat, "label": "remove from the room"})
	buttons.append({"id": "close", "label": "back"})
	panel.show_card({"title": p.name, "lines": ["a bot. it does not know."] if p.bot else [], "buttons": buttons})


func _show_host() -> void:
	if not _hosting() or room.state == "race":
		panel.show_card({})
		return
	var buttons := []
	for id: String in ["polite", "normal", "rude"]:
		buttons.append({"id": id, "label": id, "primary": room.mischief == id})
	buttons += [{"id": "more", "label": "add a bot", "half": true}, {"id": "fewer", "label": "remove a bot", "half": true}]
	if can_force:
		buttons.append({"id": "go", "label": "start without the slow ones"})
	buttons.append({"id": "close", "label": "back"})
	var bots: int = room.players.filter(func(p: Dictionary) -> bool: return p.bot).size()
	panel.show_card({"title": "how rude?", "lines": ["%d here, %d of them bots." % [room.players.size(), bots]], "buttons": buttons})


func _headline() -> String:
	var first: Dictionary = room.results.lines[0]
	if room.results.evening != "":
		return "you win the evening." if room.results.evening == _me().name else "%s wins the evening." % room.results.evening
	if first.seconds == 0:
		return "nobody got out."
	return "you won." if first.id == _me().id else "%s won." % first.name


static func _clock(s: float) -> String:
	return "%d:%02d" % [int(s) / 60, int(s) % 60]


func _show_results() -> void:
	var list: Array = room.results.lines
	var rows := []
	for i in list.size():
		var p: Dictionary = list[i]
		var time := "still in there" if p.seconds == 0 else _clock(p.seconds) if i == 0 else "+%.1f s" % (p.seconds - list[0].seconds)
		var other: bool = not p.bot and p.id != _me().id and not friends.has(p.id)
		rows.append({"id": "add_%d" % p.seat if other else "", "plus": other, "left": "%d  %s" % [i + 1, p.name], "right": "%s   +%d" % [time, p.got]})
	panel.show_card({"title": _headline(), "rows": rows, "lines": _receipts.slice(0, 5), "buttons": [
		{"id": "again", "label": "again", "primary": true}, {"id": "share", "label": "share this", "half": true}, {"id": "close", "label": "look around", "half": true}]})


static func _times(n: int) -> String:
	return "once" if n == 1 else "twice" if n == 2 else "%d times" % n


## Who did what to whom, worst first. Yours before anyone else's.
func _tell_all(results: Dictionary) -> Array:
	var by_seat := {}
	for p in results.lines:
		by_seat[str(int(p.seat))] = p
	var mine := []
	var others := []
	for p in results.lines:
		var i_did: bool = p.id == _me().id and not p.bot
		for seat in p.hits:
			if not by_seat.has(seat):
				continue
			var q: Dictionary = by_seat[seat]
			var to_me: bool = q.id == _me().id and not q.bot
			var text := "%s hit %s %s." % ["you" if i_did else p.name, "you" if to_me else q.name, _times(int(p.hits[seat]))]
			(mine if i_did or to_me else others).append([int(p.hits[seat]), text])
	for list in [mine, others]:
		list.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var out: Array = mine.slice(0, 3).map(func(a: Array) -> String: return a[1])
	for p in results.lines:
		if p.id != _me().id or p.bot:
			continue
		if p.missed > 0:
			out.append("you missed %s.%s" % [_times(int(p.missed)), " and stepped on %d of them." % int(p.own_goal) if p.own_goal > 0 else ""])
		out.append("you fell %s." % _times(int(p.falls)) if p.falls > 0 else "you never fell. suspicious.")
	return out + others.slice(0, 2).map(func(a: Array) -> String: return a[1])


func _boast() -> String:
	var lines := [_headline()]
	for i in room.results.lines.size():
		var p: Dictionary = room.results.lines[i]
		lines.append("%d. %s %s" % [i + 1, p.name, _clock(p.seconds) if p.seconds > 0 else "(still in there)"])
	return "\n".join(lines + _receipts.slice(0, 4))


## A name is quiet. Something said is a white card.
static func _dress(tag: Label, said: bool, ink: Color) -> void:
	tag.z_index = 1 if said else 0
	if not said:
		tag.remove_theme_stylebox_override("normal")
		tag.add_theme_color_override("font_color", ink)
		tag.add_theme_constant_override("outline_size", 6)
		return
	var card := StyleBoxFlat.new()
	card.bg_color = Palette.WHITE
	card.set_content_margin_all(4)
	tag.add_theme_stylebox_override("normal", card)
	tag.add_theme_color_override("font_color", Palette.BLACK)
	tag.add_theme_constant_override("outline_size", 0)
