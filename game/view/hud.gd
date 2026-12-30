class_name Hud
extends Node2D
## Everything around the board inside a level: objective, rule chip, lines,
## cards and the optional d-pad. The interface never lies.

const LEFT := 16.0

var size := Vector2(390, 844)
var inset_top := 0.0
var inset_bottom := 0.0
var level_code := ""
var par := 0
var moves := 0
## Rules that are in force right now, top to bottom: [{id, icon, text, urgent}]
var chips: Array[Dictionary] = []
## Room kept for chips, so the board does not jump when one appears.
var chip_rows := 1
var exit_locked := false
var line := ""
var icon_pulse := 0.0
var pause_pulse := 0.0
var dpad := false
var debug_text := ""
## {} or {title, body, line, note, buttons: [{id, label, primary, dim}], tap_anywhere}
var card := {}
var show_play := false

var _buttons: Array[Dictionary] = []
var _held := ""
var _pulses := {}  # chip id -> seconds left
var _clock := 0.0


func board_area() -> Rect2:
	var top := inset_top + 74.0 + 38.0 * maxi(1, chip_rows)
	var bottom := inset_bottom + (296.0 if dpad else 104.0)
	return Rect2(LEFT, top, size.x - LEFT * 2.0, maxf(120.0, size.y - top - bottom))


## Shows, changes or (with no text) removes one chip.
func set_chip(id: String, icon: String, text: String, urgent := false) -> void:
	var next := {"id": id, "icon": icon, "text": text, "urgent": urgent}
	for i in chips.size():
		if chips[i].id == id:
			if text == "":
				chips.remove_at(i)
				queue_redraw()
			elif chips[i] != next:
				chips[i] = next
				queue_redraw()
			return
	if text != "":
		chips.append(next)
		queue_redraw()


func pulse_chip(id: String, seconds: float) -> void:
	_pulses[id] = seconds
	queue_redraw()


func button_at(p: Vector2) -> String:
	for b in _buttons:
		if b.rect.grow(6.0).has_point(p):
			return b.id
	return ""


func hold(id: String) -> void:
	_held = id
	queue_redraw()


func layout() -> void:
	_buttons.clear()
	if not card.is_empty():
		var r := _card_rect()
		var y := r.end.y - 20.0
		var list: Array = card.get("buttons", [])
		for i in range(list.size() - 1, -1, -1):
			y -= 52.0
			_buttons.append(list[i].merged({"rect": Rect2(r.position.x + 20, y, r.size.x - 40, 52)}))
			y -= 10.0
	elif show_play:
		_buttons.append({"id": "pause", "rect": Rect2(size.x - LEFT - 44, inset_top + 14, 44, 44)})
		if dpad:
			var c := Vector2(size.x / 2.0, size.y - inset_bottom - 124.0)
			for d in Rules.DIRS:
				_buttons.append({"id": "dpad_" + d, "rect": Rect2(c + Vector2(Rules.DIRS[d]) * 62.0 - Vector2(29, 29), Vector2(58, 58))})
	queue_redraw()


func _process(delta: float) -> void:
	_clock += delta
	var moving := icon_pulse > 0.0 or pause_pulse > 0.0
	icon_pulse = maxf(0.0, icon_pulse - delta)
	pause_pulse = maxf(0.0, pause_pulse - delta)
	for id in _pulses.keys():
		moving = true
		_pulses[id] -= delta
		if _pulses[id] <= 0.0:
			_pulses.erase(id)
	if moving or chips.any(func(c: Dictionary) -> bool: return c.urgent):
		queue_redraw()


func _card_rect() -> Rect2:
	var h: float = 100.0 + card.get("buttons", []).size() * 62.0 + (44.0 if card.get("line", "") != "" else 0.0) + (30.0 if card.has("note") else 0.0)
	h += 12.0 if not card.get("buttons", []).is_empty() else 0.0
	var w := minf(size.x - 56.0, 340.0)
	return Rect2((size.x - w) / 2.0, size.y - inset_bottom - h - 88.0, w, h)


func _draw() -> void:
	if show_play:
		_draw_play()
	if not card.is_empty():
		_draw_card()


func _draw_play() -> void:
	var y := inset_top + 36.0
	draw_string(Palette.text, Vector2(LEFT, y + 6), level_code, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Palette.SILVER)
	var label := "reach the exit."
	var w := Palette.bold.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 19).x
	var x := (size.x - w - 34.0) / 2.0
	draw_string(Palette.bold, Vector2(x, y + 6), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 19, Palette.WHITE)
	var icon := Vector2(x + w + 22.0, y)
	Palette.draw_exit_mark(self, icon, 20.0, 2.5, exit_locked)
	if icon_pulse > 0.0 and fmod(icon_pulse, 0.4) < 0.25:
		draw_rect(Rect2(icon - Vector2(17, 17), Vector2(34, 34)), Palette.WHITE, false, 2.5)
	if card.is_empty():
		var p := Rect2(size.x - LEFT - 38, y - 19, 38, 38)
		draw_rect(p, Palette.SILVER, false, 1.5)
		if pause_pulse > 0.0 and fmod(pause_pulse, 0.4) < 0.25:
			draw_rect(p.grow(5.0), Palette.WHITE, false, 2.5)
		draw_rect(Rect2(p.get_center() + Vector2(-6, -6), Vector2(4, 12)), Palette.WHITE)
		draw_rect(Rect2(p.get_center() + Vector2(2, -6), Vector2(4, 12)), Palette.WHITE)
	for i in chips.size():
		_draw_chip(chips[i], inset_top + 84.0 + 38.0 * i)
	var foot := size.y - inset_bottom - (238.0 if dpad else 26.0)
	if line != "":
		Palette.draw_centered(self, Palette.display, Vector2(size.x / 2.0, foot - 36.0), line, _fit(Palette.display, line, 20, size.x - 24.0), Palette.WHITE)
	draw_string(Palette.text, Vector2(LEFT, foot + 5), "moves %d" % moves, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Palette.SILVER)
	draw_string(Palette.text, Vector2(size.x - LEFT - 80, foot + 5), "par %d" % par, HORIZONTAL_ALIGNMENT_RIGHT, 80, 16, Palette.SILVER)
	if debug_text != "":
		draw_string(Palette.text, Vector2(LEFT, inset_top + 66), debug_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Palette.SILVER)
	if dpad and card.is_empty():
		_draw_dpad()


func _draw_chip(chip: Dictionary, y: float) -> void:
	var w := Palette.bold.get_string_size(chip.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x + 54.0
	var r := Rect2((size.x - w) / 2.0, y - 16.0, w, 32.0)
	draw_rect(r, Palette.WHITE)
	var at := Vector2(r.position.x + 22, y)
	match chip.icon:
		"swap": Palette.draw_swap(self, at, 18.0, Palette.BLACK, 2.0)
		"clock": Palette.draw_clock(self, at, 18.0, Palette.BLACK, 2.0)
		"turn": Palette.draw_turn(self, at, 18.0, Palette.BLACK, 2.0)
		"switch": Palette.draw_switch(self, at, 18.0, Palette.BLACK, 2.0)
		"shadow": Palette.draw_followed(self, at, 18.0, Palette.BLACK)
		"twins": Palette.draw_twins(self, at, 18.0, Palette.BLACK)
		"spikes": Palette.draw_spikes(self, at, 18.0, Palette.BLACK, 1.0)
		"exit": Palette.draw_exit_mark_in(self, at, 16.0, 2.0, Palette.BLACK)
		"eye": Palette.draw_eye(self, at, 20.0, Palette.BLACK, 2.0)
	draw_string(Palette.bold, Vector2(r.position.x + 40, y + 6), chip.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Palette.BLACK)
	var pulse: float = _clock if chip.urgent else _pulses.get(chip.id, 0.0)
	if pulse > 0.0 and fmod(pulse, 0.4) < 0.25:
		draw_rect(r.grow(5.0), Palette.WHITE, false, 2.5)


func _draw_dpad() -> void:
	for b in _buttons:
		if not b.id.begins_with("dpad_"):
			continue
		var r: Rect2 = b.rect
		draw_rect(r, Palette.SILVER if _held == b.id else Palette.CHARCOAL)
		var d := Vector2(Rules.DIRS[b.id.trim_prefix("dpad_")])
		var side := Vector2(-d.y, d.x)
		var c := r.get_center()
		draw_colored_polygon([c + d * 11.0, c - d * 7.0 + side * 11.0, c - d * 7.0 - side * 11.0], Palette.WHITE)


func _draw_card() -> void:
	var r := _card_rect()
	draw_rect(r, Palette.BLACK)
	draw_rect(r, Palette.WHITE, false, 2.0)
	var mid := r.get_center().x
	Palette.draw_centered(self, Palette.heavy, Vector2(mid, r.position.y + 38), card.title, 28, Palette.WHITE)
	Palette.draw_centered(self, Palette.text, Vector2(mid, r.position.y + 70), card.body, _fit(Palette.text, card.body, 16, r.size.x - 24.0), Palette.SILVER)
	var said: String = card.get("line", "")
	if said != "":
		Palette.draw_centered(self, Palette.display, Vector2(mid, r.position.y + 108), said, _fit(Palette.display, said, 19, r.size.x - 24.0), Palette.WHITE)
	if card.has("note"):
		Palette.draw_centered(self, Palette.bold, Vector2(mid, r.position.y + (142 if said != "" else 100)), card.note, 17, Palette.WHITE)
	for b in _buttons:
		var primary: bool = b.get("primary", false)
		if primary:
			draw_rect(b.rect, Palette.SILVER if _held == b.id else Palette.WHITE)
		else:
			draw_rect(b.rect, Palette.CHARCOAL if _held == b.id else Palette.BLACK)
			draw_rect(b.rect, Palette.TRAIL if b.get("dim", false) else Palette.SILVER, false, 1.5)
		var ink := Palette.BLACK if primary else Palette.SILVER if b.get("dim", false) else Palette.WHITE
		Palette.draw_centered(self, Palette.bold, b.rect.get_center(), b.label, _fit(Palette.bold, b.label, 18, b.rect.size.x - 16.0), ink)


## Largest size up to `wanted` at which the text fits the width.
static func _fit(font: Font, s: String, wanted: int, width: float) -> int:
	var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, wanted).x
	return wanted if w <= width else maxi(11, int(wanted * width / w))
