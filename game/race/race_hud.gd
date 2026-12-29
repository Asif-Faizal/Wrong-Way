class_name RaceHud
extends Node2D
## Everything drawn over the track: your place, the time, who hit you, the line
## that shows where everyone is, and the two powers you hold.

const NAMES := {"reverse": "left is right", "lag": "lag", "wall": "wall", "trade": "trade places"}
const TH := ["1st", "2nd", "3rd", "4th", "5th", "6th"]

var size := Vector2(390, 844)
var place := 0
var clock := ""
var line := ""       # small remark under your place
var banner := ""     # what just hit you
var banner_left := 0.0
var big := ""        # the countdown
var held: Array = []
var pressed := -1
var marks: Array = []  # [[0..1 along the track, is you]]


func button(i: int) -> Rect2:
	var w := minf(size.x, 460.0)
	var x := (size.x - w) / 2.0
	return Rect2(x + 12 + i * (w / 2.0 - 4), size.y - 118, w / 2.0 - 20, 92)


func button_at(p: Vector2) -> int:
	for i in 2:
		if button(i).grow(8).has_point(p):
			return i
	return -1


func _draw() -> void:
	draw_rect(Rect2(0, 0, size.x, 92), Color(0, 0, 0, 0.82))
	draw_rect(Rect2(0, size.y - 134, size.x, 134), Color(0, 0, 0, 0.82))
	var x := maxf(16.0, size.x / 2.0 - 230.0)
	draw_string(Palette.heavy, Vector2(x, 48), TH[place], HORIZONTAL_ALIGNMENT_LEFT, -1, 30, Palette.WHITE)
	draw_string(Palette.bold, Vector2(0, 46), clock, HORIZONTAL_ALIGNMENT_RIGHT, size.x - x, 20, Palette.WHITE)
	draw_string(Palette.text, Vector2(x, 76), line, HORIZONTAL_ALIGNMENT_LEFT, size.x - x * 2, 15, Palette.SILVER)
	if banner_left > 0.0:
		var r := Rect2(x, 98, size.x - x * 2, 38)
		draw_rect(r, Palette.WHITE)
		draw_string(Palette.bold, r.position + Vector2(12, 25), banner, HORIZONTAL_ALIGNMENT_LEFT, r.size.x - 24, 16, Palette.BLACK)
	_draw_marks()
	for i in 2:
		_draw_button(i)
	if big != "":
		Palette.draw_centered(self, Palette.heavy, size * Vector2(0.5, 0.4), big, 96, Palette.WHITE)


func _draw_marks() -> void:
	var y0 := size.y - 160.0
	var y1 := 160.0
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
