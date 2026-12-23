class_name Palette
extends RefCounted
## Studio monochrome. TRAIL is the one in-between grey, taken from the plan.

const BLACK := Color("000000")
const WHITE := Color("ffffff")
const SILVER := Color("8c8c94")
const CHARCOAL := Color("1a1a1d")
const TRAIL := Color("4a4a52")

static var display: Font = _font("res://assets/fonts/Syne.ttf", 700)
static var heavy: Font = _font("res://assets/fonts/Syne.ttf", 800)
static var text: Font = _font("res://assets/fonts/SpaceGrotesk.ttf", 500)
static var bold: Font = _font("res://assets/fonts/SpaceGrotesk.ttf", 700)


static func _font(path: String, weight: int) -> Font:
	var f := FontVariation.new()
	f.base_font = load(path)
	f.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): weight}
	return f


## The real-exit mark: an outlined square with its top-right corner cut out.
## The HUD icon and the board tile both use this, so they always match.
## Locked, it goes grey and the opening is closed, in both places.
static func draw_exit_mark(on: CanvasItem, center: Vector2, size: float, width: float, locked := false) -> void:
	draw_exit_mark_in(on, center, size, width, SILVER if locked else WHITE, locked)


static func draw_exit_mark_in(on: CanvasItem, center: Vector2, size: float, width: float, ink: Color, locked := false) -> void:
	var h := size / 2.0
	var cut := size * 0.38
	on.draw_polyline([
		center + Vector2(h - cut, -h), center + Vector2(-h, -h), center + Vector2(-h, h),
		center + Vector2(h, h), center + Vector2(h, -h + cut),
	], ink, width)
	if locked:
		on.draw_polyline([center + Vector2(h - cut, -h), center + Vector2(h, -h), center + Vector2(h, -h + cut)], ink, width)
		on.draw_rect(Rect2(center - Vector2(h, h) * 0.3, Vector2(h, h) * 0.6), ink)


## Two opposed arrows, the sign for swapped controls.
static func draw_swap(on: CanvasItem, center: Vector2, size: float, color: Color, width: float) -> void:
	var h := size / 2.0
	var g := size * 0.2
	var t := size * 0.2
	on.draw_line(center + Vector2(-h, -g), center + Vector2(h, -g), color, width)
	on.draw_polyline([center + Vector2(h - t, -g - t), center + Vector2(h, -g), center + Vector2(h - t, -g + t)], color, width)
	on.draw_line(center + Vector2(-h, g), center + Vector2(h, g), color, width)
	on.draw_polyline([center + Vector2(-h + t, g - t), center + Vector2(-h, g), center + Vector2(-h + t, g + t)], color, width)


## An eye: stepping here shows the hidden floor.
static func draw_eye(on: CanvasItem, center: Vector2, size: float, color: Color, width: float) -> void:
	var h := size / 2.0
	var lid := PackedVector2Array()
	for i in 13:
		var a := PI * i / 12.0
		lid.append(center + Vector2(-cos(a) * h, -sin(a) * h * 0.62))
	for i in range(11, -1, -1):
		var a := PI * i / 12.0
		lid.append(center + Vector2(-cos(a) * h, sin(a) * h * 0.62))
	on.draw_polyline(lid, color, width)
	on.draw_circle(center, h * 0.28, color)


## A clock face: moves land late.
static func draw_clock(on: CanvasItem, center: Vector2, size: float, color: Color, width: float) -> void:
	on.draw_arc(center, size / 2.0, 0.0, TAU, 24, color, width)
	on.draw_polyline([center + Vector2(0, -size * 0.3), center, center + Vector2(size * 0.22, size * 0.1)], color, width)


## A round arrow: the maze turns.
static func draw_turn(on: CanvasItem, center: Vector2, size: float, color: Color, width: float) -> void:
	var r := size * 0.42
	on.draw_arc(center, r, -PI * 0.35, PI * 1.25, 20, color, width)
	var tip := center + Vector2.from_angle(-PI * 0.35) * r
	on.draw_colored_polygon([tip + Vector2(-size * 0.26, -size * 0.12), tip + Vector2(size * 0.12, -size * 0.26), tip + Vector2(size * 0.1, size * 0.16)], color)


## A button on a plate, up or pressed.
static func draw_switch(on: CanvasItem, center: Vector2, size: float, color: Color, width: float, down := false) -> void:
	var h := size / 2.0
	on.draw_line(center + Vector2(-h, h * 0.6), center + Vector2(h, h * 0.6), color, width)
	var top := h * 0.3 if down else -h * 0.5
	on.draw_rect(Rect2(center + Vector2(-h * 0.6, top), Vector2(h * 1.2, h * 0.6 - top)), color)


## Two heads, one behind the other: something repeats your steps.
static func draw_followed(on: CanvasItem, center: Vector2, size: float, color: Color) -> void:
	for side in [-1.0, 1.0]:
		var at := center + Vector2(size * 0.27 * side, 0)
		var ink := Color(color, 0.45) if side < 0.0 else color
		on.draw_circle(at + Vector2(0, -size * 0.24), size * 0.2, ink)
		on.draw_rect(Rect2(at + Vector2(-size * 0.2, 0), Vector2(size * 0.4, size * 0.5)), ink)


## Two heads side by side, one the negative of the other.
static func draw_twins(on: CanvasItem, center: Vector2, size: float, color: Color) -> void:
	for side in [-1.0, 1.0]:
		var at := center + Vector2(size * 0.27 * side, 0)
		var body := Rect2(at + Vector2(-size * 0.2, 0), Vector2(size * 0.4, size * 0.5))
		if side < 0.0:
			on.draw_circle(at + Vector2(0, -size * 0.24), size * 0.2, color)
			on.draw_rect(body, color)
		else:
			on.draw_arc(at + Vector2(0, -size * 0.24), size * 0.17, 0.0, TAU, 16, color, 1.5)
			on.draw_rect(body.grow(-0.75), color, false, 1.5)


## Three spikes. `up` is 1 when they are out, 0 when only their holes show.
static func draw_spikes(on: CanvasItem, center: Vector2, size: float, color: Color, up: float) -> void:
	for i in 3:
		var foot := center + Vector2((i - 1) * size * 0.36, size * 0.36)
		if up <= 0.0:
			on.draw_circle(foot, size * 0.06, color)
		else:
			on.draw_colored_polygon([foot + Vector2(-size * 0.15, 0), foot + Vector2(0, -size * 0.8 * up), foot + Vector2(size * 0.15, 0)], color)


## A doorway. Doors with the same mark belong together.
static func draw_door(on: CanvasItem, center: Vector2, size: float, color: Color, width: float, ring: int) -> void:
	var h := size / 2.0
	var w := size * 0.34
	var arch := PackedVector2Array([center + Vector2(-w, h)])
	for i in 9:
		arch.append(center + Vector2(-cos(PI * i / 8.0) * w, -h + w - sin(PI * i / 8.0) * w))
	arch.append(center + Vector2(w, h))
	on.draw_polyline(arch, color, width)
	on.draw_line(center + Vector2(-h, h), center + Vector2(h, h), color, width)
	var at := center + Vector2(0, size * 0.05)
	var r := size * 0.15
	match ring % 3:
		0: on.draw_circle(at, r, color)
		1: on.draw_colored_polygon([at + Vector2(0, -r * 1.2), at + Vector2(r * 1.2, r), at + Vector2(-r * 1.2, r)], color)
		2: on.draw_rect(Rect2(at - Vector2(r, r), Vector2(r, r) * 2.0), color)


static func draw_centered(on: CanvasItem, font: Font, at: Vector2, s: String, size: int, color: Color) -> void:
	var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	on.draw_string(font, at + Vector2(-w / 2.0, (font.get_ascent(size) - font.get_descent(size)) / 2.0), s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
