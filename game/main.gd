extends Node2D
## Runs one level at a time. Owns input, timing, presentation and the bridge;
## every gameplay decision is made by Sim.

const SWIPE := 24.0
const RUNTIME_VERSION := "0.7.0"
const BORED_AFTER := 8.0
const SIT_AFTER := 20.0
const DEFAULT_NAV := [{"id": "exit", "label": "leave", "primary": false}]

var bridge := Bridge.new()
var board := BoardView.new()
var walker := Walker.new()
var shadow := Walker.new()  # repeats your steps, some moves behind
var twin := Walker.new()    # does what you do, the wrong way round
var hud := Hud.new()
var sim: Sim
var mischief: Mischief
var help: Help
var race: RaceGame  # with friends, instead of a level

var session := ""
var nav: Array = DEFAULT_NAV
var settings := {"dpad": false, "haptics": true, "effects": 0.8, "reduce_motion": false}
var look := {}  # what the player wears
var debug_overlay := false
## Parts of the screen the app says are covered by system bars, 0 to 1.
var covered := {"top": 0.0, "bottom": 0.0}

var _run := 1
var _attempt := 1
var _fails := 0
var _bonks := 0
var _walked := 0  # moves in every attempt of this run
var _offered := false
var _asked := false  # waiting for the app to answer
var _under := {}     # the card that was up before the help card
var _lines: Array[String] = []
var _exit_moves := 0
var _played := 0.0
var _outcome_sent := false
var _idle := 0.0
var _idle_said := false
var _card_in := -1.0
var _next_card := {}
var _touch := -1
var _anchor := Vector2.ZERO
var _last_dir := Vector2i.ZERO
var _swiped := false
var _button := ""
var _sounds := {}


func _ready() -> void:
	board.process_priority = -1  # the walker stands on a board that has already moved
	for n in [board, shadow, twin, walker, hud, bridge]:
		add_child(n)
	walker.visible = false
	shadow.visible = false
	twin.visible = false
	twin.negative = true
	shadow.modulate = Color(Palette.SILVER, 0.75)
	shadow.grey = true
	for s in ["step", "bonk", "thud", "click", "fall", "win", "beat", "spawn", "turn", "gate", "unlock", "reveal", "crack", "scurry", "zap", "slide", "door", "spike"]:
		var p := AudioStreamPlayer.new()
		p.stream = load("res://assets/sfx/%s.wav" % s)
		add_child(p)
		_sounds[s] = p
	get_viewport().size_changed.connect(_relayout)
	_relayout()
	bridge.received.connect(_on_message)
	_send("runtime_ready", {"runtime_version": RUNTIME_VERSION, "godot": Engine.get_version_info().string, "protocol": Protocol.VERSION})
	if not bridge.hosted:
		_standalone()


# --- bridge -----------------------------------------------------------------

func _send(type: String, payload := {}) -> void:
	bridge.send(Protocol.encode(type, session, payload))


func _error(code: String, message: String) -> void:
	push_warning("%s: %s" % [code, message])
	_send("runtime_error", {"code": code, "message": message})


func _on_message(text: String) -> void:
	var result := Protocol.decode(text)
	if result.has("error"):
		_error(result.error.code, result.error.message)
		return
	var c: Dictionary = result.command
	if c.type in Protocol.NEEDS_SESSION and not c.type in ["load_level", "open_race"] and c.session != session:
		_error("stale_command", "'%s' is for a level that is no longer loaded" % c.type)
		return
	match c.type:
		"open_race":
			_open_race(c.session, c.payload)
		"race_note":
			if race != null:
				race.note(str(c.payload.get("text", "")))
		"race_friends":
			if race != null:
				race.set_friends(c.payload.get("friends", []))
		"race_back":
			if race != null:
				race.back()
		"initialize_game":
			_apply_settings(c.payload.get("settings", {}))
			_send("runtime_ready", {"runtime_version": RUNTIME_VERSION, "godot": Engine.get_version_info().string, "protocol": Protocol.VERSION})
		"load_level":
			_load(c.session, c.payload)
		"start_level":
			_start()
		"pause_game":
			_pause("app")
		"resume_game":
			_resume()
		"restart_level":
			if sim != null:
				_restart()
		"update_game_settings":
			_apply_settings(c.payload)
		"update_help":
			_help_answered(c.payload)
		"set_debug_options":
			debug_overlay = OS.is_debug_build() and c.payload.get("overlay", false) == true
		"suspend_runtime":
			_pause("suspend")
			_unload()
			_close_race()


func _apply_settings(s: Variant) -> void:
	if not s is Dictionary:
		_error("bad_payload", "settings must be an object")
		return
	for key in settings:
		if s.has(key):
			if key == "effects":
				settings[key] = clampf(float(s[key]), 0.0, 1.0) if s[key] is float or s[key] is int else settings[key]
			else:
				settings[key] = s[key] == true
	walker.reduce_motion = settings.reduce_motion
	shadow.reduce_motion = settings.reduce_motion
	twin.reduce_motion = settings.reduce_motion
	board.reduce_motion = settings.reduce_motion
	if s.has("look"):
		look = Skins.clean(s.look)
		walker.wear(look)
		# Your clothes, without the company. The twin wears nothing: it has to be
		# the other one at a glance.
		shadow.wear({"hat": look.get("hat"), "top": look.get("top"), "bottom": look.get("bottom"), "shoes": look.get("shoes"), "hold": look.get("hold")})
	hud.dpad = settings.dpad
	_relayout()


func _load(new_session: String, payload: Dictionary) -> void:
	var params: Variant = payload.get("params", {})
	var data := LevelData.load_id(str(payload.get("level_id", "")), params if params is Dictionary else {})
	if not data.is_valid():
		_error("invalid_level", "; ".join(data.errors))
		return
	_close_race()
	session = new_session
	nav = DEFAULT_NAV
	if payload.get("nav") is Array and not payload.nav.is_empty():
		nav = payload.nav.filter(func(n: Variant) -> bool: return n is Dictionary and n.has("id") and n.has("label"))
	_cover(payload)
	sim = Sim.new(data)
	mischief = Mischief.new()
	help = Help.new(data)
	help.update(payload.get("help"))
	_asked = false
	_run = 1
	_new_run()
	board.setup(sim)
	hud.level_code = data.code
	hud.par = data.par
	hud.chip_rows = 0
	for m in ["reverse_controls", "delayed_movement", "rotating_maze", "conditional_exit", "invisible_path", "rewrites", "shadow", "twin", "spikes"]:
		if m in data.mechanics:
			hud.chip_rows += 1
	hud.show_play = true
	board.visible = true
	walker.visible = true
	_begin_attempt()
	_send("level_loaded", {"level_id": data.id, "code": data.code, "name": data.name, "content_version": data.content_version, "par": data.par})


func _cover(payload: Dictionary) -> void:
	var insets: Variant = payload.get("insets", {})
	for side in covered:
		var part: Variant = insets.get(side, 0.0) if insets is Dictionary else 0.0
		covered[side] = clampf(part, 0.0, 0.2) if part is float or part is int else 0.0


## A room with friends. The app gives an address and a ticket, and hears back
## only when a player wants something from it.
func _open_race(new_session: String, payload: Dictionary) -> void:
	_unload()
	_close_race()
	session = new_session
	_cover(payload)
	race = RaceGame.new()
	race.sound = _sound
	race.buzz = _buzz
	race.reduce_motion = settings.reduce_motion
	race.look = look
	race.set_friends(payload.get("friends", []))
	race.asked.connect(func(a: Dictionary) -> void:
		if a.action == "leave":
			_send("navigation_requested", {"target": "exit"})
		else:
			_send("race_action", a))
	_relayout()  # before the room's first frame, which a slow phone shows for a second
	add_child(race)
	race.open(str(payload.get("url", "")), str(payload.get("ticket", "")))
	_send("race_opened")


func _close_race() -> void:
	if race != null:
		race.link.close()
		race.queue_free()
		race = null


func _unload() -> void:
	if sim == null:
		return
	_send_metrics()
	sim = null
	help = null
	board.marks.clear()
	board.sim = null
	board.visible = false
	walker.visible = false
	shadow.visible = false
	twin.visible = false
	hud.show_play = false
	hud.card = {}
	hud.layout()


# --- run flow ---------------------------------------------------------------

func _run_id() -> String:
	return "%s-%d" % [session, _run]


func _new_run() -> void:
	_attempt = 1
	_fails = 0
	_bonks = 0
	_walked = 0
	_offered = false
	_played = 0.0
	_lines.clear()
	_outcome_sent = false


func _begin_attempt() -> void:
	sim.reset()
	mischief.begin_attempt()
	mischief.helped = help.marks != ""
	help.begin_attempt()
	board.clear()
	board.marks = help.ahead()
	hud.card = {}
	hud.chips.clear()
	_show_rules()
	hud.line = sim.level.hint
	hud.moves = 0
	_card_in = -1.0
	_exit_moves = 0
	_idle = 0.0
	_idle_said = false
	_touch = -1
	_button = ""
	hud.hold("")
	walker.frozen = false
	shadow.frozen = false
	_relayout()
	walker.play("spawn")
	shadow.visible = false
	twin.frozen = false
	twin.visible = sim.has_twin()
	twin.play("spawn")


func _start() -> void:
	if sim == null or sim.state != Sim.State.READY:
		return
	sim.start()
	_sound("spawn")
	_send("level_started", {"run_id": _run_id(), "attempt": _attempt})


func _restart() -> void:
	if sim.state == Sim.State.COMPLETED:
		_send_metrics()  # the finished run, before its numbers are cleared
		_run += 1
		_new_run()
		help.marks = ""  # cleared, so the next run is their own again
	else:
		_attempt += 1
	_begin_attempt()
	_send("level_restarted", {"run_id": _run_id(), "attempt": _attempt})
	_start()


func _pause(reason: String) -> void:
	if sim == null or not sim.pause():
		return
	_drop_touch()
	walker.frozen = true
	shadow.frozen = true
	twin.frozen = true
	hud.card = {"title": "paused", "body": "%s %s" % [sim.level.code, sim.level.name], "buttons": [
		{"id": "resume", "label": "resume", "primary": true},
		{"id": "restart", "label": "restart"},
	] + _help_button() + [
		{"id": "exit", "label": _exit_label()},
	]}
	hud.layout()
	_send("pause_state_changed", {"paused": true, "reason": reason})


func _resume() -> void:
	if sim == null or not sim.resume():
		return
	walker.frozen = false
	shadow.frozen = false
	twin.frozen = false
	hud.card = {}
	hud.layout()
	_send("pause_state_changed", {"paused": false, "reason": "resume"})


func _exit_label() -> String:
	for n in nav:
		if n.id == "exit":
			return n.label
	return "leave"


## Android's Back. Same rule as the Flutter side: pause while playing, else leave.
func _back() -> void:
	if race != null:
		race.back()
		return
	if sim != null and sim.state == Sim.State.PLAYING:
		_pause("button")
	else:
		_press("exit")


func _press(id: String) -> void:
	_sound("click")
	match id:
		"pause":
			_pause("button")
		"resume":
			_resume()
		"restart", "retry":
			_restart()
		"help":
			_open_help()
		"help_back":
			hud.card = _under
			hud.layout()
		"help_nudge":
			help.ask_nudge()
			_show_help()
		"help_some", "help_all", "help_skip":
			_ask(id.trim_prefix("help_"))
		_:
			_send_metrics()
			_send("navigation_requested", {"target": id})


func _process(_delta: float) -> void:
	if sim == null:
		return
	if board.is_turning():
		walker.follow(board.feet(sim.pos))
		if shadow.visible:
			shadow.follow(board.feet(sim.shadow_cell()))
		if twin.visible:
			twin.follow(board.feet(sim.twin))
	walker.coming = sim.pending() if sim.level.delay_ticks > 0 and sim.state == Sim.State.PLAYING else []


func _physics_process(delta: float) -> void:
	if sim == null:
		return
	if _card_in > 0.0:
		_card_in -= delta
		if _card_in <= 0.0:
			hud.card = _next_card
			hud.layout()
	if sim.state != Sim.State.PLAYING:
		return
	_played += delta
	_idle += delta
	sim.tick()
	var happened := sim.events.duplicate()
	sim.events.clear()
	for e in happened:
		_show(e)
	_show_rules()
	if sim.state == Sim.State.PLAYING:
		_check_idle()
		_check_stuck()
	if debug_overlay:
		hud.debug_text = "tick %d  pos %s  reversed %s" % [sim.tick_count, sim.pos, sim.rules.reversed]
		hud.queue_redraw()


## The rules in force, as chips. These always tell the truth.
func _show_rules() -> void:
	if sim.level.turn_ticks > 0:
		var left := sim.seconds_to_turn()
		hud.set_chip("turn", "turn", "turns in %d" % ceili(left), left <= minf(2.0, sim.level.turn_ticks / 120.0) and sim.state == Sim.State.PLAYING)
	if sim.level.delay_ticks > 0:
		hud.set_chip("delay", "clock", "moves land %s s late" % String.num(float(sim.level.delay_ticks) / LevelData.TICKS_PER_SECOND, 2))
	if not sim.level.switches.is_empty():
		var left := sim.level.switches.size() - sim.pressed.size()
		hud.set_chip("lock", "switch", "exit open" if left == 0 else "exit locked · %d %s left" % [left, "switch" if left == 1 else "switches"])
	if sim.shown_until > 0:
		hud.set_chip("path", "eye", "path showing" if sim.path_shown() else "path hidden")
	if sim.level.shadow > 0:
		hud.set_chip("shadow", "shadow", "followed · %d behind" % sim.level.shadow)
	if sim.has_twin():
		hud.set_chip("twin", "twins", "twin · left is right" if sim.level.twin == "mirror" else "twin · all opposite")
	if "spikes" in sim.level.mechanics:
		hud.set_chip("spikes", "spikes", "spikes · every %drd step" % LevelData.SPIKE_STEPS)
	if not sim.fired.is_empty():
		var times: int = _exit_moves
		hud.set_chip("rewrites", "exit", "maze changed" if times == 0 else "exit moved" if times == 1 else "exit moved %d times" % times)
	if hud.exit_locked != sim.exit_locked():
		hud.exit_locked = sim.exit_locked()
		hud.queue_redraw()


func _check_idle() -> void:
	if _idle > SIT_AFTER and not _idle_said:
		_idle_said = true
		walker.play("sit")
		_say(mischief.respond({"type": "idle"}, sim))
	elif _idle > BORED_AFTER and _idle <= SIT_AFTER and walker.pose == "idle":
		walker.play("bored")


# --- help -------------------------------------------------------------------

func _help_offered() -> bool:
	return help.offered(_fails, _played, _walked)


func _help_button() -> Array:
	return [{"id": "help", "label": "ask a favour"}] if _help_offered() else []


## Some levels cannot be failed, so nobody would see the button on the fail
## card. Says once where it is.
func _check_stuck() -> void:
	if _offered or not _help_offered() or hud.line != "":
		return
	_offered = true
	if help.marks == "" and _fails == 0:
		hud.line = "stuck? help is under pause."
		hud.pause_pulse = 2.4
		hud.queue_redraw()


func _open_help() -> void:
	_under = hud.card
	_show_help()


func _show_help(note := "") -> void:
	var buttons := []
	if help.nudge == "":
		buttons.append({"id": "help_nudge", "label": "a nudge · free"})
	for o in help.options:
		buttons.append({"id": "help_" + o.id, "label": "%s · %s" % [Help.NAMES[o.id], _count(o.cost)], "dim": o.cost > help.favours})
	buttons.append({"id": "help_back", "label": "never mind" if help.nudge == "" else "back"})
	hud.card = {"title": "favours", "body": "you have %d" % help.favours, "line": note if note != "" else help.nudge, "buttons": buttons}
	hud.layout()


static func _count(favours: float) -> String:
	return "%d favour%s" % [favours, "" if favours == 1 else "s"]


## The app keeps the balance, so it decides. One question at a time.
func _ask(id: String) -> void:
	for o in help.options:
		if o.id == id and o.cost > help.favours:
			_show_help("%s short. clear levels to earn more." % _count(o.cost - help.favours))
			return
	if not _asked:
		_asked = true
		_send("help_requested", {"id": id})


func _help_answered(answer: Dictionary) -> void:
	if help == null:
		return
	help.update(answer)
	if answer.get("earned", 0) > 0:
		for c in [_next_card, hud.card]:
			if c.get("title") == "cleared":
				c["note"] = "+%s" % _count(answer.earned)
		hud.layout()
	if not _asked:
		return
	_asked = false
	match answer.get("granted"):
		"some", "all":
			help.used.append(answer.granted)
			_restart()
		"skip":
			help.used.append("skip")
			_press("next")
		_:
			_show_help()


## Turns one Sim event into motion, sound, a line and, if useful, a message.
func _show(e: Dictionary) -> void:
	var reply := mischief.respond(e, sim)
	match e.type:
		"moved":
			board.trail[e.from] = true
			for c in e.path.slice(0, -1):
				board.trail[c] = true
			_walked += 1
			help.moved(e.to)
			board.marks = help.ahead()
			hud.moves = sim.moves
			hud.line = ""
			hud.queue_redraw()
			walker.hop(board.feet(e.to), mischief.is_rushing())
			_move_shadow()
			_sound("slide" if e.slid > 0 else "step")
		"warped":
			walker.warp_after_hop(board.feet(e.to))
			_sound("door")
			_mechanic("doors", "warped")
		"twin_moved":
			twin.hop(board.feet(e.to), false)
		"twin_warped":
			twin.warp_after_hop(board.feet(e.to))
		"twin_blocked":
			twin.bump(e.dir)
		"beam_on":
			_sound("zap")
		"blocked":
			_bonks += 1
			walker.bump(e.dir)
			_sound("bonk")
			_buzz(12)
			if e.get("locked", false):
				walker.play("shrug")
				_mechanic("conditional_exit", "locked")
		"walls_moved":
			_sound("beat")
		"passage_opened", "passage_shut":
			_sound("gate")
		"turned":
			board.start_turn()
			walker.play_after_hop("wobble")
			_sound("turn")
			_buzz(20)
			_mechanic("rotating_maze", "turned")
		"path_shown":
			walker.play_after_hop("peek")
			_sound("reveal")
			_mechanic("invisible_path", "shown")
		"switch_pressed":
			hud.pulse_chip("lock", 0.8)
			_sound("unlock" if e.left == 0 else "click")
			_buzz(20)
			if e.left == 0:
				board.flash_exit()
			_mechanic("conditional_exit", "pressed", {"left": e.left})
		"crumbled":
			board.crumble(e.cell)
			_sound("crack")
		"rewritten":
			board.rewrite(e.cells, e.exit_from, e.exit_moved)
			if e.exit_moved:
				_exit_moves += 1
			hud.pulse_chip("rewrites", 0.8)
			walker.play_after_hop("stare")
			_sound("scurry" if e.exit_moved else "gate")
			_buzz(20)
			_mechanic("rewrites", "exit_moved" if e.exit_moved else "changed")
		"rule_changed":
			hud.set_chip("swap", "swap", "left / right swapped" if e.active else "left / right normal")
			hud.pulse_chip("swap", 0.8)
			walker.play_after_hop("dizzy")
			_sound("click")
			_buzz(20)
			_mechanic("reverse_controls", "rule_on" if e.active else "rule_off")
		"fake_exit":
			if not board.revealed.has(e.cell):
				board.revealed[e.cell] = 0.0
			walker.play_after_hop("stare")
			_sound("thud")
			_buzz(30)
			_mechanic("fake_exit", "stepped_on", {"visit": e.visit})
		"failed":
			_show_fail(e, reply)
		"completed":
			_show_clear(reply)
	_say(reply, e.get("locked", false))


func _move_shadow() -> void:
	var at: Variant = sim.shadow_cell()
	if at == null:
		return
	if shadow.visible:
		shadow.hop(board.feet(at), false)
	else:
		shadow.visible = true
		shadow.place(board.feet(at))
		shadow.play("spawn")
		_sound("spawn")


func _mechanic(id: String, event: String, more := {}) -> void:
	_send("mechanic_event", {"mechanic": id, "event": event, "tick": sim.tick_count}.merged(more))


func _say(reply: Dictionary, about_lock := false) -> void:
	if reply.is_empty():
		return
	_lines.append(reply.id)
	if not sim.state == Sim.State.COMPLETED:
		hud.line = reply.line
	if reply.pulse == "icon":
		hud.icon_pulse = 1.6
	elif reply.pulse == "chip":
		for c in hud.chips:
			if (c.id == "lock") == about_lock and not c.id in ["rewrites", "shadow", "twin", "spikes"]:
				hud.pulse_chip(c.id, 1.6)
	hud.queue_redraw()


func _show_fail(e: Dictionary, reply: Dictionary) -> void:
	_fails += 1
	help.failed(e, sim, mischief.slid(), mischief.broke(e.cell))
	board.marks.clear()
	_drop_touch()
	if e.reason == "trapdoor":
		board.open_trapdoor(e.cell)
	var card_in := 0.45
	if e.reason == "lost":
		if sim.at(e.cell) == "T":
			board.open_trapdoor(e.cell)
		if sim.at(e.cell) in ["_", "T"]:
			twin.play_after_hop("fall")
			_sound("fall")
			card_in = Walker.FALL_TIME
		else:
			twin.play_after_hop("flat")
			_sound("thud")
		walker.play_after_hop("stare")
	elif e.reason in ["fell", "trapdoor"]:
		card_in = Walker.FALL_TIME
		walker.play_after_hop("fall")
		_sound("fall")
	else:
		walker.play_after_hop("flat")
		if e.reason == "met":
			twin.play_after_hop("flat")
		_sound("spike" if e.reason == "spiked" else "zap" if e.reason == "zapped" else "thud")
	_buzz(60)
	_next_card = {"title": "lost the twin" if e.reason == "lost" else e.reason, "body": "tap anywhere to retry", "tap_anywhere": true, "buttons": _help_button()}
	_card_in = card_in
	_send("level_failed", {
		"run_id": _run_id(), "attempt": _attempt, "reason": e.reason, "cell": [e.cell.x, e.cell.y],
		"moves": sim.moves, "seconds": snappedf(sim.seconds(), 0.01), "line_id": reply.get("id", ""),
	})


func _show_clear(reply: Dictionary) -> void:
	_drop_touch()
	hud.line = ""
	walker.play_after_hop("smug" if reply.get("pose") == "smug" else "win")
	_sound("win")
	var retries := _attempt - 1
	var body := "%d %s · par %d" % [sim.moves, "move" if sim.moves == 1 else "moves", sim.level.par]
	if retries > 0:
		body += " · %d %s" % [retries, "retry" if retries == 1 else "retries"]
	body += " · %d s" % ceili(sim.seconds())
	_next_card = {"title": "cleared", "body": body, "line": reply.get("line", ""), "buttons": _clear_buttons()}
	_card_in = 0.7
	if _outcome_sent:
		return
	_outcome_sent = true
	_send("level_completed", {
		"run_id": _run_id(), "level_id": sim.level.id, "content_version": sim.level.content_version,
		"moves": sim.moves, "par": sim.level.par, "retries": retries, "helped": help.marks != "",
		"seconds": snappedf(sim.seconds(), 0.01), "line_id": reply.get("id", ""),
	})


## Going on comes first, then retry, then whatever else the app offers.
func _clear_buttons() -> Array:
	var primary := nav.filter(func(n: Dictionary) -> bool: return n.get("primary", false) == true)
	var rest := nav.filter(func(n: Dictionary) -> bool: return n.get("primary", false) != true)
	return primary + [{"id": "retry", "label": "retry"}] + rest


func _send_metrics() -> void:
	_send("playtest_metrics", {
		"run_id": _run_id(), "level_id": sim.level.id, "attempts": _attempt, "fails": _fails,
		"bonks": _bonks, "seconds_played": snappedf(_played, 0.1), "lines": _lines.duplicate(),
		"help_offered": _help_offered(), "help_used": help.used.duplicate(),
	})


# --- input ------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed and _touch == -1:
			_touch = event.index
			_anchor = event.position
			_last_dir = Vector2i.ZERO
			_swiped = false
			_button = hud.button_at(event.position)
			hud.hold(_button)
			if _button.begins_with("dpad_"):
				_move(Rules.DIRS[_button.trim_prefix("dpad_")])
		elif not event.pressed and event.index == _touch:
			_release(event.position)
	elif event is InputEventScreenDrag and event.index == _touch and _button == "":
		_drag(event.position)
	elif event is InputEventKey and event.pressed and not event.echo:
		_key(event.keycode)


## A swipe fires as soon as it is long enough, not on release. Turning a corner
## without lifting the finger fires again; going further the same way does not.
func _drag(at: Vector2) -> void:
	var d := at - _anchor
	if d.length() < SWIPE:
		return
	var dir := Vector2i(int(signf(d.x)), 0) if absf(d.x) > absf(d.y) else Vector2i(0, int(signf(d.y)))
	_anchor = at
	if dir == _last_dir:
		return
	_last_dir = dir
	_swiped = true
	_move(dir)


func _release(at: Vector2) -> void:
	var id := _button
	_drop_touch()
	if id != "" and not id.begins_with("dpad_"):
		if hud.button_at(at) == id:
			_press(id)
	elif hud.card.get("tap_anywhere", false) and not _swiped:
		_restart()


func _drop_touch() -> void:
	_touch = -1
	_button = ""
	hud.hold("")


func _key(code: Key) -> void:
	var dirs := {KEY_UP: "up", KEY_DOWN: "down", KEY_LEFT: "left", KEY_RIGHT: "right"}
	if dirs.has(code):
		_move(Rules.DIRS[dirs[code]])
	elif code in [KEY_SPACE, KEY_ENTER, KEY_R] and hud.card.get("tap_anywhere", false):
		_restart()
	elif code == KEY_ESCAPE and sim != null:
		if sim.state == Sim.State.PAUSED:
			_resume()
		else:
			_pause("button")


func _move(dir: Vector2i) -> void:
	if sim == null or sim.state != Sim.State.PLAYING:
		return
	_idle = 0.0
	if walker.pose in ["bored", "sit"]:
		walker.play("idle")
	mischief.note_input(sim.tick_count)
	sim.request_move(dir)


# --- helpers ----------------------------------------------------------------

func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_pause("background")
		NOTIFICATION_WM_GO_BACK_REQUEST:
			_back()


func _relayout() -> void:
	var view := get_viewport_rect().size
	hud.size = view
	if OS.has_feature("mobile"):
		var window := Vector2(DisplayServer.window_get_size())
		var safe := DisplayServer.get_display_safe_area()
		var k := view.y / maxf(window.y, 1.0)
		hud.inset_top = maxf(0.0, safe.position.y * k)
		hud.inset_bottom = maxf(0.0, (window.y - safe.end.y) * k)
	hud.inset_top = maxf(hud.inset_top if OS.has_feature("mobile") else 0.0, covered.top * view.y)
	hud.inset_bottom = maxf(hud.inset_bottom if OS.has_feature("mobile") else 0.0, covered.bottom * view.y)
	hud.layout()
	if race != null and view.y > 0.0:
		race.covered = {"top": hud.inset_top / view.y, "bottom": hud.inset_bottom / view.y}
	if sim != null:
		board.fit(hud.board_area())
		walker.cell = board.cell
		shadow.cell = board.cell
		if sim.shadow_cell() != null:
			shadow.place(board.feet(sim.shadow_cell()))
		twin.cell = board.cell
		if sim.has_twin():
			twin.place(board.feet(sim.twin))
		walker.place(board.feet(sim.pos))


func _sound(id: String) -> void:
	if settings.effects > 0.0:
		_sounds[id].volume_db = linear_to_db(settings.effects)
		_sounds[id].play()


func _buzz(ms: int) -> void:
	if settings.haptics:
		Input.vibrate_handheld(ms)


## Development run with no host: `-- --level=w01_l07`.
func _standalone() -> void:
	var id := "w01_l03"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--level="):
			id = a.trim_prefix("--level=")
	_load("dev", {"level_id": id})
	_start()
