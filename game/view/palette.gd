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
static func draw_exit_mark(on: CanvasItem, center: Vector2, size: float, width: float) -> void:
	var h := size / 2.0
	var cut := size * 0.38
	on.draw_polyline([
		center + Vector2(h - cut, -h), center + Vector2(-h, -h), center + Vector2(-h, h),
		center + Vector2(h, h), center + Vector2(h, -h + cut),
	], WHITE, width)


## Two opposed arrows, the sign for swapped controls.
static func draw_swap(on: CanvasItem, center: Vector2, size: float, color: Color, width: float) -> void:
	var h := size / 2.0
	var g := size * 0.2
	var t := size * 0.2
	on.draw_line(center + Vector2(-h, -g), center + Vector2(h, -g), color, width)
	on.draw_polyline([center + Vector2(h - t, -g - t), center + Vector2(h, -g), center + Vector2(h - t, -g + t)], color, width)
	on.draw_line(center + Vector2(-h, g), center + Vector2(h, g), color, width)
	on.draw_polyline([center + Vector2(-h + t, g - t), center + Vector2(-h, g), center + Vector2(-h + t, g + t)], color, width)


static func draw_centered(on: CanvasItem, font: Font, at: Vector2, s: String, size: int, color: Color) -> void:
	var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	on.draw_string(font, at + Vector2(-w / 2.0, (font.get_ascent(size) - font.get_descent(size)) / 2.0), s, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
