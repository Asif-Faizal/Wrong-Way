class_name RacePanel
extends Node2D
## A card over the race: results, the host's choices, one player, leaving.
## {title, lines: [text], rows: [{id, left, right, plus}], buttons: [{id, label, primary, half}]}

const ROW := 40.0
const LINE := 24.0
const BUTTON := 50.0

var size := Vector2(390, 844)
var bottom := 0.0
var card := {}
var held := ""
var _hits: Array[Dictionary] = []
var _box := Rect2()


func show_card(c: Dictionary) -> void:
	card = c
	held = ""
	layout()


func layout() -> void:
	_hits.clear()
	queue_redraw()
	if card.is_empty():
		return
	var w := minf(size.x - 32.0, 400.0)
	var lines: Array = card.get("lines", [])
	var rows: Array = card.get("rows", [])
	var buttons: Array = card.get("buttons", [])
	var bars := 0.0
	for b in buttons:
		bars += 0.5 if b.get("half", false) else 1.0
	var h := 64.0 + rows.size() * ROW + lines.size() * LINE + ceilf(bars) * (BUTTON + 8.0) + (12.0 if not rows.is_empty() else 0.0) + (12.0 if not lines.is_empty() else 0.0) + 8.0
	_box = Rect2((size.x - w) / 2.0, maxf(8.0, (size.y - bottom - h) * 0.55), w, h)
	var y := _box.position.y + 60.0
	for r in rows:
		if r.get("id", "") != "":
			_hits.append({"id": r.id, "rect": Rect2(_box.position.x + 8, y, w - 16, ROW)})
		y += ROW
	if not rows.is_empty():
		y += 12.0
	y += lines.size() * LINE + (12.0 if not lines.is_empty() else 0.0)
	var left := true
	for b in buttons:
		if b.get("half", false):
			var bw := (w - 32.0 - 8.0) / 2.0
			_hits.append({"id": b.id, "rect": Rect2(_box.position.x + 16 + (0.0 if left else bw + 8.0), y, bw, BUTTON), "button": b})
			if not left:
				y += BUTTON + 8.0
			left = not left
		else:
			_hits.append({"id": b.id, "rect": Rect2(_box.position.x + 16, y, w - 32, BUTTON), "button": b})
			y += BUTTON + 8.0


func hit(p: Vector2) -> String:
	for h in _hits:
		if h.rect.has_point(p):
			return h.id
	return ""


func _draw() -> void:
	if card.is_empty():
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.6))
	draw_rect(_box, Palette.BLACK)
	draw_rect(_box, Palette.WHITE, false, 2.0)
	var x := _box.position.x + 16.0
	var w := _box.size.x - 32.0
	draw_string(Palette.heavy, Vector2(x, _box.position.y + 42), card.title, HORIZONTAL_ALIGNMENT_LEFT, w, Hud._fit(Palette.heavy, card.title, 28, w), Palette.WHITE)
	var y := _box.position.y + 60.0
	for r in card.get("rows", []):
		if held != "" and held == r.get("id", ""):
			draw_rect(Rect2(x - 8, y, w + 16, ROW), Palette.CHARCOAL)
		var right := w - (34.0 if r.get("plus", false) else 0.0)
		var rw := Palette.text.get_string_size(r.get("right", ""), HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		draw_string(Palette.bold, Vector2(x, y + 26), r.left, HORIZONTAL_ALIGNMENT_LEFT, right - rw - 8, Hud._fit(Palette.bold, r.left, 17, right - rw - 8), Palette.WHITE)
		draw_string(Palette.text, Vector2(x, y + 26), r.get("right", ""), HORIZONTAL_ALIGNMENT_RIGHT, right, 15, Palette.SILVER)
		if r.get("plus", false):
			var c := Vector2(x + w - 11, y + ROW / 2.0)
			draw_rect(Rect2(c - Vector2(12, 12), Vector2(24, 24)), Palette.WHITE)
			draw_line(c - Vector2(6, 0), c + Vector2(6, 0), Palette.BLACK, 2.5)
			draw_line(c - Vector2(0, 6), c + Vector2(0, 6), Palette.BLACK, 2.5)
		y += ROW
		draw_line(Vector2(x, y), Vector2(x + w, y), Palette.CHARCOAL, 1.0)
	if card.has("rows") and not card.rows.is_empty():
		y += 12.0
	for l in card.get("lines", []):
		draw_string(Palette.text, Vector2(x, y + 17), l, HORIZONTAL_ALIGNMENT_LEFT, w, Hud._fit(Palette.text, l, 16, w), Palette.WHITE)
		y += LINE
	for h in _hits:
		if not h.has("button"):
			continue
		var b: Dictionary = h.button
		var on: bool = held == h.id
		if b.get("primary", false):
			draw_rect(h.rect, Palette.SILVER if on else Palette.WHITE)
		else:
			draw_rect(h.rect, Palette.CHARCOAL if on else Palette.BLACK)
			draw_rect(h.rect, Palette.SILVER, false, 1.5)
		Palette.draw_centered(self, Palette.bold, h.rect.get_center(), b.label, Hud._fit(Palette.bold, b.label, 17, h.rect.size.x - 12.0), Palette.BLACK if b.get("primary", false) else Palette.WHITE)
