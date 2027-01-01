class_name RaceHud
extends Node2D
## Everything drawn over the track and the lobby: your place, the time, who hit
## you, the line that shows where everyone is, the two powers you hold, the
## score on the lobby wall, and a row of small buttons.

const NAMES := {"reverse": "left is right", "lag": "lag", "wall": "wall", "trade": "trade places"}
const TH := ["1st", "2nd", "3rd", "4th", "5th", "6th"]
const FOOT := 134.0
const BAR := 44.0  # the small buttons

var size := Vector2(390, 844)
var top := 0.0       # covered by the system
var bottom := 0.0
var lobby := true
var place := 0
var code := ""
var clock := ""
var line := ""       # small remark under your place
var banner := ""     # what just hit you
var banner_left := 0.0
var big := ""        # the countdown
var held: Array = []
var pressed := -1
var marks: Array = []  # [[0..1 along the track, is you]]
var score: Array = []  # [name, points] on the wall
var receipt := ""
var wall := Rect2()
var bar: Array = []    # [{id, label}]
var pressed_bar := ""
var watching := false


func _left() -> float:
	return maxf(16.0, size.x / 2.0 - 230.0)


func button(i: int) -> Rect2:
	var w := minf(size.x, 460.0)
	var x := (size.x - w) / 2.0
	return Rect2(x + 12 + i * (w / 2.0 - 4), size.y - bottom - 118, w / 2.0 - 20, 92)


func button_at(p: Vector2) -> int:
	for i in 2:
		if button(i).grow(8).has_point(p):
			return i
	return -1


func _bar_rect(i: int) -> Rect2:
	var w := size.x - _left() * 2.0 - (0.0 if lobby else 16.0)
	var each := (w - 8.0 * (bar.size() - 1)) / bar.size()
	return Rect2(_left() + i * (each + 8.0), size.y - bottom - FOOT - BAR + 4, each, BAR - 8)


func bar_at(p: Vector2) -> String:
	for i in bar.size():
		if _bar_rect(i).grow(4).has_point(p):
			return bar[i].id
	if lobby and Rect2(size.x - _left() - 96, top + 14, 96, 48).has_point(p):
		return "invite"
	if lobby and wall.has_point(p):
		return "players"
	return ""


func _draw() -> void:
	draw_rect(Rect2(0, 0, size.x, top + 92), Color(0, 0, 0, 0.82))
	draw_rect(Rect2(0, size.y - bottom - FOOT - BAR, size.x, bottom + FOOT + BAR), Color(0, 0, 0, 0.82))
	var x := _left()
	draw_string(Palette.heavy, Vector2(x, top + 48), code if lobby else "watching" if watching else TH[place], HORIZONTAL_ALIGNMENT_LEFT, -1, 30, Palette.WHITE)
	if lobby:
		var r := Rect2(size.x - x - 96, top + 16, 96, 38)
		draw_rect(r, Palette.SILVER if pressed_bar == "invite" else Palette.WHITE)
		Palette.draw_centered(self, Palette.bold, r.get_center(), "invite", 17, Palette.BLACK)
		_draw_wall(x)
	else:
		draw_string(Palette.bold, Vector2(0, top + 46), clock, HORIZONTAL_ALIGNMENT_RIGHT, size.x - x, 20, Palette.WHITE)
		_draw_marks()
	draw_string(Palette.text, Vector2(x, top + 78), line, HORIZONTAL_ALIGNMENT_LEFT, size.x - x * 2, Hud._fit(Palette.text, line, 15, size.x - x * 2), Palette.SILVER)
	if banner_left > 0.0:
		var r := Rect2(x, top + 98, size.x - x * 2, 38)
		draw_rect(r, Palette.WHITE)
		draw_string(Palette.bold, r.position + Vector2(12, 25), banner, HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 24, Hud._fit(Palette.bold, banner, 16, r.size.x - 24), Palette.BLACK)
	for i in 2:
		_draw_button(i)
	for i in bar.size():
		var r := _bar_rect(i)
		draw_rect(r, Palette.CHARCOAL if pressed_bar == bar[i].id else Palette.BLACK)
		draw_rect(r, Palette.TRAIL, false, 1.5)
		Palette.draw_centered(self, Palette.bold, r.get_center(), bar[i].label, Hud._fit(Palette.bold, bar[i].label, 15, r.size.x - 8), Palette.WHITE)
	if big != "":
		var at := size * Vector2(0.5, 0.42)
		draw_circle(at, 74, Color(0, 0, 0, 0.75))
		Palette.draw_centered(self, Palette.heavy, at, big, 96 if big.length() < 2 else 48, Palette.WHITE)


## The score so far, two rows of three, and the last thing worth remembering.
func _draw_wall(x: float) -> void:
	if wall.size.y < 40.0:
		return
	var w := (size.x - x * 2.0) / 3.0
	for i in score.size():
		var at := Vector2(x + (i % 3) * w, wall.position.y + 18 + (i / 3) * 24)
		var n: String = str(score[i][1])
		draw_string(Palette.heavy, at, n, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Palette.WHITE)
		var used := Palette.heavy.get_string_size(n, HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x + 6.0
		draw_string(Palette.text, at + Vector2(used, 0), score[i][0], HORIZONTAL_ALIGNMENT_LEFT, w - used - 6, 15, Palette.SILVER)
	if receipt != "" and wall.size.y >= 72.0:
		draw_string(Palette.bold, Vector2(x, wall.position.y + 68), receipt, HORIZONTAL_ALIGNMENT_LEFT, size.x - x * 2, Hud._fit(Palette.bold, receipt, 16, size.x - x * 2), Palette.WHITE)


func _draw_marks() -> void:
	var y0 := size.y - bottom - FOOT - BAR - 14.0
	var y1 := top + 160.0
	var x := size.x - 7.0
	draw_line(Vector2(x, y0), Vector2(x, y1), Palette.TRAIL, 3.0)
	for m in marks:
		var at := Vector2(x, lerpf(y0, y1, m[0]))
		draw_circle(at, 6.0, Palette.BLACK)
		draw_circle(at, 5.0, Palette.WHITE if m[1] else Palette.SILVER)


func _draw_button(i: int) -> void:
	var r := button(i)
	if i >= held.size():
		draw_rect(r, Palette.TRAIL, false, 2.0)
		Palette.draw_centered(self, Palette.text, r.get_center(), "empty", 15, Palette.TRAIL)
		return
	var on := pressed == i
	draw_rect(r, Palette.WHITE if on else Palette.BLACK)
	draw_rect(r, Palette.WHITE, false, 2.0)
	var ink := Palette.BLACK if on else Palette.WHITE
	CourseView.draw_power(self, r.get_center() - Vector2(0, 16), 30, held[i], ink)
	Palette.draw_centered(self, Palette.bold, r.get_center() + Vector2(0, 26), NAMES[held[i]], 16, ink)
