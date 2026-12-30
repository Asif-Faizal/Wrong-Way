class_name Skins
extends RefCounted
## Clothes and company for the character, read from skins/skins.json. The app
## draws the same file (app/lib/skins.dart), so a look is the same in both.
## The format is in docs/skins.md. A look is {slot: id}, only for what is worn.

const FILE := "res://skins/skins.json"
const SLOTS := ["hat", "top", "bottom", "shoes", "skin", "trail", "hold", "pet"]
const PLAIN := {"fill": "#ffffff", "ink": "#000000"}

static var _items := {}   # slot -> id -> item
static var _shapes := {}  # the text of a shape -> what to draw


static func item(slot: String, id: String) -> Dictionary:
	if _items.is_empty():
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FILE))
		for s in SLOTS:
			_items[s] = {}
			for i in data[s]:
				_items[s][i.id] = i
	return _items.get(slot, {}).get(id, {})


## Only what exists. Looks come from other phones too, maybe from newer ones.
static func clean(look: Variant) -> Dictionary:
	var out := {}
	if look is Dictionary:
		for slot in SLOTS:
			if look.get(slot) is String and not item(slot, look[slot]).is_empty():
				out[slot] = look[slot]
	return out


## `paint` turns a colour from the file into the one to use.
static func draw(on: CanvasItem, shapes: Array, paint: Callable) -> void:
	for text in shapes:
		var s := shape(text)
		var ink: Color = paint.call(s.color)
		match s.kind:
			"fill":
				on.draw_colored_polygon(s.points, ink)
			"circle":
				on.draw_circle(s.at, s.r, ink)
			"stroke":
				on.draw_polyline(s.points, ink, s.width)
				if s.round:
					for p in s.points:
						on.draw_circle(p, s.width / 2.0, ink)


static func shape(text: String) -> Dictionary:
	if not _shapes.has(text):
		_shapes[text] = _parse(text)
	return _shapes[text]


static func _parse(text: String) -> Dictionary:
	var parts := text.split(" ")
	var n: Array[float] = []
	for p in parts.slice(2):
		n.append(p.to_float())
	var out := {"kind": "fill", "color": parts[1]}
	match parts[0]:
		"circle":
			return {"kind": "circle", "color": parts[1], "at": Vector2(n[0], n[1]), "r": n[2]}
		"oval":
			out.points = _curve(Vector2(n[0], n[1]), Vector2(n[2], n[3]), 0.0, 360.0).slice(1)
		"pie":
			var points := _curve(Vector2(n[0], n[1]), Vector2(n[2], n[2]), n[3], n[4])
			if fposmod(n[4] - n[3], 360.0) != 180.0:  # a half needs no middle
				points.append(Vector2(n[0], n[1]))
			out.points = points
		"rect":
			out.points = _box(Rect2(n[0], n[1], n[2], n[3]), n[4] if n.size() > 4 else 0.0)
		"poly":
			out.points = _pairs(n)
		"line":
			return {"kind": "stroke", "color": parts[1], "width": n[0], "points": _pairs(n.slice(1)), "round": true}
		"arc":
			return {"kind": "stroke", "color": parts[1], "width": n[0], "points": _curve(Vector2(n[1], n[2]), Vector2(n[3], n[3]), n[4], n[5]), "round": false}
		"ring":
			return {"kind": "stroke", "color": parts[1], "width": n[0], "points": _curve(Vector2(n[1], n[2]), Vector2(n[3], n[4]), 0.0, 360.0), "round": false}
		_:
			push_error("unknown shape: %s" % text)
			out.points = PackedVector2Array()
	return out


static func _pairs(n: Array[float]) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(0, n.size() - 1, 2):
		out.append(Vector2(n[i], n[i + 1]))
	return out


## Clockwise, in degrees, from the right.
static func _curve(at: Vector2, r: Vector2, from: float, to: float) -> PackedVector2Array:
	if to <= from:
		to += 360.0
	var steps := maxi(4, ceili((to - from) / 15.0))
	var out := PackedVector2Array()
	for i in steps + 1:
		out.append(at + Vector2.from_angle(deg_to_rad(lerpf(from, to, float(i) / steps))) * r)
	return out


static func _box(b: Rect2, r: float) -> PackedVector2Array:
	if r <= 0.0:
		return PackedVector2Array([b.position, Vector2(b.end.x, b.position.y), b.end, Vector2(b.position.x, b.end.y)])
	r = minf(r, minf(b.size.x, b.size.y) / 2.0 - 0.01)
	var inner := b.grow(-r)
	var out := PackedVector2Array()
	for c in [[inner.end, 0.0], [Vector2(inner.position.x, inner.end.y), 90.0], [inner.position, 180.0], [Vector2(inner.end.x, inner.position.y), 270.0]]:
		for i in 5:
			out.append(c[0] + Vector2.from_angle(deg_to_rad(c[1] + i * 22.5)) * r)
	return out
