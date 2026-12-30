class_name Walker
extends Node2D
## The player character: a flat rig of head, body and limbs, posed in code.
## It only follows the logical tile. Nothing here can change where the player is.
## Rig space is 40 wide with the feet on y = 45; the node origin is the feet.

const HOP_TIME := 0.13
## Seconds each reaction plays before returning to idle. 0 loops, -1 holds.
const LENGTH := {
	"idle": 0.0, "bored": 0.0, "sit": 0.0, "walk": HOP_TIME, "bonk": 0.4, "stare": 1.0,
	"dizzy": 0.4, "fall": -1.0, "flat": -1.0, "spawn": 0.3, "win": -1.0, "smug": -1.0,
	"shrug": 0.7, "peek": 0.9, "wobble": 0.7,
}
const FALL_TIME := 0.75
const TRAIL_TIME := 0.8
## The light is a few thin sheets on top of each other: [width in cells, how solid].
const GLOW := [[0.56, 0.025], [0.48, 0.03], [0.4, 0.035], [0.32, 0.04], [0.24, 0.05], [0.16, 0.06], [0.08, 0.1]]
## Where a pet stands, in rig units from the middle between the feet. Always the
## same side, so it stays clear of the hand that holds something.
const PET_AT := Vector2(-15, 0)

## Drawn as your negative: the twin.
var negative := false
## Races: something to tell people apart if they wear nothing of their own.
## 0 nothing, 1 hat, 2 belt, 3 bow, 4 cape, 5 crown.
var outfit := 0
## What they wear, {slot: id}. Set it with wear(). Looks only.
var look := {}
## Drawn without colours: the shadow.
var grey := false
var _warp := Vector2.INF  # where a door will put you

# Arms and legs are shoulder/elbow/hand and hip/knee/foot, left then right.
const ARMS := {
	"down": [Vector2(13, 23), Vector2(11, 28), Vector2(9, 33), Vector2(27, 23), Vector2(29, 28), Vector2(31, 33)],
	"up": [Vector2(13, 22), Vector2(10, 17), Vector2(8, 11), Vector2(27, 22), Vector2(30, 17), Vector2(32, 11)],
	"out": [Vector2(13, 23), Vector2(8, 22), Vector2(4, 21), Vector2(27, 23), Vector2(32, 22), Vector2(36, 21)],
	"hip": [Vector2(13, 23), Vector2(8, 28), Vector2(13, 32), Vector2(27, 23), Vector2(32, 28), Vector2(27, 32)],
	"shrug": [Vector2(13, 22), Vector2(7, 25), Vector2(4, 19), Vector2(27, 22), Vector2(33, 25), Vector2(36, 19)],
	"shade": [Vector2(13, 23), Vector2(11, 28), Vector2(9, 33), Vector2(27, 22), Vector2(33, 16), Vector2(26, 7)],
	"rub": [Vector2(13, 23), Vector2(11, 28), Vector2(9, 33), Vector2(27, 23), Vector2(32, 15), Vector2(26, 7)],
}
const LEGS := {
	"stand": [Vector2(17, 33), Vector2(16, 39), Vector2(16, 45), Vector2(23, 33), Vector2(24, 39), Vector2(24, 45)],
	"step": [Vector2(17, 33), Vector2(15, 39), Vector2(12, 44), Vector2(23, 33), Vector2(26, 38), Vector2(28, 43)],
	"sit": [Vector2(17, 33), Vector2(12, 32), Vector2(9, 36), Vector2(23, 33), Vector2(28, 32), Vector2(31, 36)],
	"kick": [Vector2(17, 33), Vector2(13, 36), Vector2(12, 41), Vector2(23, 33), Vector2(27, 35), Vector2(29, 40)],
}
const POSES := {
	"idle": ["down", "stand", "smile"], "bored": ["hip", "stand", "flat"], "sit": ["down", "sit", "flat"],
	"walk": ["down", "step", "smile"], "bonk": ["rub", "stand", "flat"], "stare": ["down", "stand", "flat"],
	"dizzy": ["out", "stand", "wave"], "fall": ["up", "kick", "o"], "flat": ["out", "sit", "flat"],
	"spawn": ["out", "step", "o"], "win": ["up", "step", "smile"], "smug": ["hip", "stand", "smug"],
	"shrug": ["shrug", "stand", "flat"], "peek": ["shade", "stand", "o"], "wobble": ["out", "stand", "o"],
}

var cell := 60.0
var reduce_motion := false
var frozen := false
var pose := "idle"

var _t := 0.0
var _clock := 0.0
var _joints: PackedVector2Array = []
var _from := Vector2.ZERO
var _to := Vector2.ZERO
var _hop := 1.0
var _lean := 0.0
var _facing := 0.0
var _then := ""
## Moves on their way: [{dir, left}]. Shown above the head, oldest first.
var coming: Array = []
var _worn := {}  # slot -> item
var _paint := Callable()
var _track: Array = []   # where the light trail is: [place, age], oldest first
var _sparks: Array = []  # [place, age, seconds to live, colour, size]
var _since_spark := 0.0
var _pet := Vector2.INF  # beside our own position, not relative to it
var _pet_goes := 0.0     # how fast it is going, in cells a second
var _pet_side := 1.0


func wear(new_look: Variant) -> void:
	look = Skins.clean(new_look)
	_worn.clear()
	for slot in look:
		_worn[slot] = Skins.item(slot, look[slot])
	_track.clear()
	_sparks.clear()
	_pet = Vector2.INF


## Whether something sticks out above the head.
func is_tall() -> bool:
	return _worn.has("hat") if not look.is_empty() else outfit in [1, 5]


func place(at: Vector2) -> void:
	_from = at
	_to = at
	_warp = Vector2.INF
	_hop = 1.0
	_facing = 0.0
	position = at
	_track.clear()
	_pet = Vector2.INF


## Keeps the feet on a tile that is itself moving, without changing the pose.
func follow(at: Vector2) -> void:
	_to = at
	if _hop >= 1.0:
		position = at


func hop(to: Vector2, rushing: bool) -> void:
	if _warp != Vector2.INF:
		place(_warp)
	_from = position
	_to = to
	_hop = 0.0
	_facing = signf(to.x - _from.x)
	_lean = 0.22 if rushing else 0.08
	play("walk")


## Once the current hop has landed, carry on from somewhere else.
func warp_after_hop(to: Vector2) -> void:
	_warp = to
	if _hop >= 1.0:
		_arrive()


func _arrive() -> void:
	if _warp != Vector2.INF:
		place(_warp)
		if _then == "":
			play("spawn")


func bump(dir: Vector2i) -> void:
	_facing = float(dir.x)
	play("bonk")


## Plays a pose; `then` follows once the current hop has landed.
func play(p: String) -> void:
	pose = p
	_t = 0.0
	_then = ""


func play_after_hop(p: String) -> void:
	if _hop >= 1.0:
		play(p)
	else:
		_then = p


func _process(delta: float) -> void:
	if frozen:
		return
	_clock += delta
	_t += delta
	if _hop < 1.0:
		_hop = minf(1.0, _hop + delta / HOP_TIME)
		var was := position
		position = _from.lerp(_to, ease(_hop, 0.6))
		_leave_light(was)
		if _hop >= 1.0:
			_arrive()
			if _then != "":
				play(_then)
			elif pose == "walk":
				play("idle")
	var length: float = LENGTH[pose]
	if length > 0.0 and _t >= length and _hop >= 1.0:
		play("idle")
	_ease_joints(delta)
	_age_light(delta)
	_move_pet(delta)
	queue_redraw()


func _ease_joints(delta: float) -> void:
	var arms: Array = ARMS[POSES[pose][0]]
	if _worn.has("hold"):  # that hand is busy, so the other one does it
		if POSES[pose][0] in ["rub", "shade"]:
			arms = [arms[3], arms[4], arms[5], arms[0], arms[1], arms[2]].map(func(p: Vector2) -> Vector2: return Vector2(40.0 - p.x, p.y))
		elif POSES[pose][0] == "hip":
			arms = arms.slice(0, 3) + ARMS.down.slice(3)
	var want := PackedVector2Array(arms + LEGS[POSES[pose][1]])
	if _joints.is_empty():
		_joints = want
	var k := 1.0 - exp(-delta * 28.0)
	for i in want.size():
		_joints[i] = _joints[i].lerp(want[i], k)


# --- the light behind you, and who comes along ---------------------------------------

func _leave_light(was: Vector2) -> void:
	if not _worn.has("trail"):
		return
	if _track.is_empty():
		_track.append([was, 0.0])
	_track.append([position, 0.0])
	_since_spark += was.distance_to(position)
	var colors: Array = _worn.trail.get("glitter", [])
	while _since_spark > cell * 0.16:
		_since_spark -= cell * 0.16
		if not colors.is_empty():
			var off := Vector2(randf_range(-0.16, 0.16), randf_range(-0.7, -0.06)) * cell
			_sparks.append([was.lerp(position, randf()) + off, 0.0, randf_range(0.45, 1.0), Color(colors.pick_random()), randf_range(0.018, 0.04)])


func _age_light(delta: float) -> void:
	for p in _track:
		p[1] += delta
	while not _track.is_empty() and _track[0][1] > TRAIL_TIME:
		_track.pop_front()
	for s in _sparks:
		s[1] += delta
	_sparks = _sparks.filter(func(s: Array) -> bool: return s[1] < s[2])


func _move_pet(delta: float) -> void:
	if not _worn.has("pet"):
		return
	# It does not jump after you. It goes back to where it was safe, and looks.
	var to := (_from if pose == "fall" else position) + PET_AT * _scale()
	if _pet == Vector2.INF:
		_pet = to
	var was := _pet
	_pet = _pet.lerp(to, 1.0 - exp(-delta * 11.0))
	_pet_goes = was.distance_to(_pet) / maxf(delta, 0.001) / cell
	_pet_side = signf(_pet.x - was.x) if absf(_pet.x - was.x) > cell * 0.01 else 1.0


func _scale() -> float:
	return cell * 0.92 / 54.0


## Thin on purpose: the board has to stay readable through it.
func _draw_light() -> void:
	draw_set_transform(-position)
	var glow: Array = _worn.trail.get("glow", [])
	if not glow.is_empty() and _track.size() > 1:
		var points := PackedVector2Array()
		var ages := PackedFloat32Array()
		for p in _track:
			if points.is_empty() or points[-1].distance_squared_to(p[0] + Vector2(0, -0.34) * cell) > 0.5:
				points.append(p[0] + Vector2(0, -0.34) * cell)
				ages.append(p[1] / TRAIL_TIME)
		if points.size() > 1:
			for layer in GLOW:
				var colors := PackedColorArray()
				for a in ages:
					var at := a * (glow.size() - 1)
					var c := Color(glow[int(at)]).lerp(Color(glow[mini(int(at) + 1, glow.size() - 1)]), fmod(at, 1.0))
					colors.append(Color(c, layer[1] * (1.0 - a)))
				draw_polyline_colors(points, colors, cell * layer[0])
	for s in _sparks:
		var part: float = s[1] / s[2]
		var shine := 1.0 if reduce_motion else 0.55 + 0.45 * sin(s[1] * 22.0 + s[4] * 900.0)
		var c := Color(s[3], (1.0 - part) * 0.8 * shine)
		var at: Vector2 = s[0] + (Vector2.ZERO if reduce_motion else Vector2(0, part * part * 0.14 * cell))
		var r: float = s[4] * cell * 1.5
		draw_colored_polygon([at + Vector2(0, -r), at + Vector2(r * 0.6, 0), at + Vector2(0, r), at + Vector2(-r * 0.6, 0)], c)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_pet() -> void:
	var up: float = _worn.pet.get("fly", 0.0)
	if not reduce_motion:
		var going := clampf(_pet_goes, 0.0, 1.0)
		match _worn.pet.gait:
			"walk": up += absf(sin(_clock * 17.0)) * 2.0 * going
			"hop": up += absf(sin(_clock * 11.0)) * 6.0 * going
			"fly": up += sin(_clock * 3.4) * 1.6
	var s := _scale()
	draw_set_transform_matrix(Transform2D(Vector2(s * _pet_side, 0), Vector2(0, s), _pet - position - Vector2(0, up * s)))
	Skins.draw(self, _worn.pet.parts, _color.bind(1.0))
	draw_set_transform_matrix(Transform2D.IDENTITY)


## A colour from the file, on this character right now.
func _color(name: String, fade: float) -> Color:
	var skin: Dictionary = _worn.get("skin", Skins.PLAIN)
	match name:
		"skin": name = skin.fill
		"ink": name = skin.get("ink", "#000000")
	var c := Color(name)
	if grey:
		var l := c.get_luminance()
		c = Color(l, l, l, c.a)
	c.a *= fade
	return c


func _draw() -> void:
	if _joints.is_empty():
		return
	var s := cell * 0.92 / 54.0
	var offset := Vector2.ZERO
	var angle := 0.0
	var squash := Vector2.ONE
	var fade := 1.0
	var look_at_us := Vector2(_facing * 1.2, 0.0)
	var motion := 0.0 if reduce_motion else 1.0
	match pose:
		"idle", "bored":
			offset.y = -absf(sin(_clock * 2.4)) * 2.0 * motion
			if fmod(_clock, 4.0) < 0.9:
				look_at_us = Vector2(0, 0.6) if pose == "idle" else Vector2(sin(_clock * 7.0) * 1.8, 0)
			else:
				look_at_us.y = -1.0
		"sit":
			offset.y = 9.0
		"walk":
			offset.y = -sin(_hop * PI) * 9.0 * motion
			angle = _lean * _facing * motion
		"bonk":
			offset.x = -_facing * 3.0 * maxf(0.0, 1.0 - _t * 5.0)
			angle = sin(_t * 30.0) * 0.08 * maxf(0.0, 1.0 - _t * 2.5) * motion
		"stare", "smug":
			look_at_us = Vector2.ZERO
			if pose == "smug":
				offset.y = (1.6 if sin(_t * 9.0) > 0.0 and _t < 0.8 else 0.0) * motion
		"wobble":
			angle = sin(_t * 14.0) * 0.22 * maxf(0.0, 1.0 - _t / 0.7) * motion
		"peek":
			look_at_us = Vector2(sin(_t * 9.0) * 1.8, -0.8)
		"shrug":
			offset.y = -2.0 * sin(minf(1.0, _t * 4.0) * PI) * motion
			look_at_us = Vector2.ZERO
		"dizzy":
			angle = sin(_t * 26.0) * 0.16 * motion
		"spawn":
			offset.y = -40.0 * maxf(0.0, 1.0 - _t / 0.16) * motion
			if _t > 0.16:
				squash = Vector2(1.08, 0.92).lerp(Vector2.ONE, minf(1.0, (_t - 0.16) / 0.14))
		"win":
			offset.y = -absf(sin(_t * 7.0)) * 8.0 * motion if _t < 0.9 else 0.0
		"fall":
			# Hangs, looks at the player, then drops into the gap.
			look_at_us = Vector2.ZERO
			var drop := clampf((_t - 0.38) / (FALL_TIME - 0.38), 0.0, 1.0)
			offset.y = -4.0 + sin(_t * 40.0) * 0.8 * motion + drop * drop * 46.0
			squash = Vector2.ONE * (1.0 - drop * 0.75)
			fade = 1.0 - drop
		"flat":
			squash = Vector2(1.25, 0.28).lerp(Vector2(1.0, 1.0), 0.0 if _t > 0.08 else 1.0 - _t / 0.08)
			look_at_us = Vector2.ZERO
	if _worn.has("trail"):
		_draw_light()
	var base := Transform2D(angle, squash * s, 0.0, offset * s) * Transform2D(0.0, Vector2(-20, -45))
	draw_set_transform_matrix(base)
	var ink := Color(Palette.WHITE, fade)
	if _worn.is_empty() or negative:
		var dark := Color(Palette.BLACK, fade)
		_draw_body(ink, 1.6 if negative else 0.0)
		if negative:  # a black figure with a white edge, and a white face
			_draw_body(dark, 0.0)
			dark = ink
		_draw_face(look_at_us, dark)
		_draw_outfit(ink, Color(Palette.BLACK, fade))
	else:
		_draw_dressed(base, look_at_us, fade)
	_draw_extras(Color(Palette.SILVER, fade))
	draw_set_transform_matrix(Transform2D.IDENTITY)
	if _worn.has("pet"):
		_draw_pet()
	_draw_coming()


## From the back to the front: cape, legs, shoes, body, clothes, arms, head,
## hat, and whatever is in the hand.
func _draw_dressed(base: Transform2D, look_at_us: Vector2, fade: float) -> void:
	_paint = _color.bind(fade)
	var top: Dictionary = _worn.get("top", {})
	var bottom: Dictionary = _worn.get("bottom", {})
	var hat: Dictionary = _worn.get("hat", {})
	var skin: Dictionary = _worn.get("skin", Skins.PLAIN)
	var fill := _color("skin", fade)
	if skin.has("edge"):
		_draw_body(_color(skin.edge, fade), 1.1)
	Skins.draw(self, top.get("back", []) + hat.get("back", []), _paint)
	for side in [6, 9]:
		var hip := _joints[side]
		var knee := _joints[side + 1]
		var foot := _joints[side + 2]
		_limb([hip, knee, foot], fill, 3.4)
		if bottom.has("legs"):
			var leg := [hip, hip.lerp(knee, 0.95)] if bottom.legs[1] == "short" else [hip, knee, knee.lerp(foot, 0.72)]
			_limb(leg, _color(bottom.legs[0], fade), 4.8)
			if bottom.has("stripe"):
				var out := Vector2(-1.5 if side == 6 else 1.5, 0)
				draw_polyline(leg.map(func(p: Vector2) -> Vector2: return p + out), _color(bottom.stripe, fade), 1.0)
	if _worn.has("shoes"):
		for side in [8, 11]:
			var turned := -1.0 if side == 8 and not _worn.shoes.get("same", false) else 1.0
			draw_set_transform_matrix(base * Transform2D(Vector2(turned, 0), Vector2(0, 1), _joints[side]))
			Skins.draw(self, _worn.shoes.parts, _paint)
		draw_set_transform_matrix(base)
	_draw_trunk(fill, 0.0)
	Skins.draw(self, skin.get("parts", []).filter(_on_body), _paint)
	if bottom.has("waist"):
		draw_colored_polygon(Skins._box(Rect2(12.8, 29.4, 14.4, 5.0), 2.0), _color(bottom.waist, fade))
	if top.has("body"):
		draw_colored_polygon(Skins._box(Rect2(12.6, 18.6, 14.8, 13.0), 2.2), _color(top.body, fade))
	# A coat hangs over the trousers, a belt sits on the shirt.
	Skins.draw(self, bottom.get("parts", []) + top.get("parts", []), _paint)
	for side in [0, 3]:
		var shoulder := _joints[side]
		var elbow := _joints[side + 1]
		var hand := _joints[side + 2]
		_limb([shoulder, elbow, hand], fill, 3.4)
		if top.has("sleeves"):
			_limb([shoulder, shoulder.lerp(elbow, 0.9)] if top.sleeves[1] == "short" else [shoulder, elbow, elbow.lerp(hand, 0.6)],
				_color(top.sleeves[0], fade), 4.6)
	draw_circle(Vector2(20, 11), 8.0, fill)
	Skins.draw(self, skin.get("parts", []).filter(func(t: String) -> bool: return not _on_body(t)), _paint)
	_draw_face(look_at_us, _color("ink", fade))
	Skins.draw(self, hat.get("parts", []), _paint)
	if _worn.has("hold"):
		var swing := sin(_clock * 1.9) * 0.07 if _worn.hold.get("sway", false) and not reduce_motion else 0.0
		draw_set_transform_matrix(base * Transform2D(swing, _joints[5]))
		Skins.draw(self, _worn.hold.parts, _paint)
		draw_circle(Vector2.ZERO, 1.7, fill)
		draw_set_transform_matrix(base)


## Marks on the skin are for the body below y 19 and for the head above it.
static func _on_body(text: String) -> bool:
	var s := Skins.shape(text)
	return (s.at if s.kind == "circle" else s.points[0]).y > 19.0


func _limb(points: Array, ink: Color, width: float) -> void:
	draw_polyline(points, ink, width)
	for p in points:
		draw_circle(p, width / 2.0, ink)


func _draw_trunk(ink: Color, edge: float) -> void:
	draw_rect(Rect2(13, 21, 14, 11).grow(edge), ink)
	draw_rect(Rect2(15, 19, 10, 15).grow(edge), ink)
	for corner in [Vector2(15, 21), Vector2(25, 21), Vector2(15, 32), Vector2(25, 32)]:
		draw_circle(corner, 2.0 + edge, ink)


func _draw_body(ink: Color, edge: float) -> void:
	for limb in 4:
		var a := _joints[limb * 3]
		var b := _joints[limb * 3 + 1]
		var c := _joints[limb * 3 + 2]
		draw_line(a, b, ink, 3.4 + edge * 2.0)
		draw_line(b, c, ink, 3.4 + edge * 2.0)
		for joint in [a, b, c]:
			draw_circle(joint, 1.7 + edge, ink)
	_draw_trunk(ink, edge)
	draw_circle(Vector2(20, 11), 8.0 + edge, ink)


func _draw_outfit(ink: Color, dark: Color) -> void:
	match outfit:
		1:
			draw_rect(Rect2(11, 2, 18, 2.5), ink)
			draw_rect(Rect2(14.5, -6, 11, 8), ink)
		2:
			draw_rect(Rect2(12, 26, 16, 3.5), dark)
		3:
			draw_colored_polygon([Vector2(20, 21), Vector2(13.5, 17.5), Vector2(13.5, 24.5)], dark)
			draw_colored_polygon([Vector2(20, 21), Vector2(26.5, 17.5), Vector2(26.5, 24.5)], dark)
		4:
			draw_colored_polygon([Vector2(14, 20), Vector2(26, 20), Vector2(33, 39), Vector2(7, 39)], Color(Palette.SILVER, ink.a * 0.75))
		5:
			draw_colored_polygon([Vector2(13, 3), Vector2(13, -5), Vector2(16.5, -1), Vector2(20, -6), Vector2(23.5, -1), Vector2(27, -5), Vector2(27, 3)], ink)


## Each delayed move is an arrow that fills up until it lands.
func _draw_coming() -> void:
	var size := cell * 0.26
	for i in coming.size():
		var at := Vector2((i - (coming.size() - 1) / 2.0) * size * 1.35, -cell * 1.12)
		var d := Vector2(coming[i].dir)
		var side := Vector2(-d.y, d.x)
		draw_circle(at, size * 0.62, Palette.BLACK)
		draw_arc(at, size * 0.62, -PI / 2.0, -PI / 2.0 + TAU * (1.0 - coming[i].left), 24, Palette.WHITE, 2.0)
		draw_colored_polygon([at + d * size * 0.38, at - d * size * 0.22 + side * size * 0.32, at - d * size * 0.22 - side * size * 0.32], Palette.WHITE)


func _draw_face(look: Vector2, ink: Color) -> void:
	var blink := fmod(_clock, 3.1) < 0.1 and pose != "fall"
	for x in [17.2, 22.8]:
		var eye := Vector2(x, 10.0) + look
		if blink:
			draw_line(eye - Vector2(1.5, 0), eye + Vector2(1.5, 0), ink, 0.9)
		else:
			draw_circle(eye, 1.5, ink)
	var m := Vector2(look.x, look.y * 0.5)
	match POSES[pose][2]:
		"smile":
			draw_arc(Vector2(20, 13.6) + m, 3.2, 0.5, PI - 0.5, 8, ink, 1.4)
		"flat":
			draw_line(Vector2(17, 15.5) + m, Vector2(23, 15.5) + m, ink, 1.5)
		"o":
			draw_circle(Vector2(20, 15.4) + m, 1.6, ink)
		"wave":
			draw_polyline([Vector2(16.5, 15.6), Vector2(18, 14.6), Vector2(20, 15.8), Vector2(21.8, 14.6), Vector2(23.4, 15.6)], ink, 1.4)
		"smug":
			draw_polyline([Vector2(17, 15.6), Vector2(20.5, 16.0), Vector2(23.5, 14.0)], ink, 1.5)


func _draw_extras(ink: Color) -> void:
	if pose == "bonk" and _t < 0.3:
		var side := 1.0 if _facing >= 0.0 else -1.0
		draw_line(Vector2(20 + 11 * side, 4), Vector2(20 + 15 * side, 0), ink, 1.6)
		draw_line(Vector2(20 + 12 * side, 8), Vector2(20 + 17 * side, 7), ink, 1.6)
	elif pose == "dizzy":
		var swing := sin(_t * 16.0) * 4.0
		Palette.draw_swap(self, Vector2(20 + swing, -3), 11.0, ink, 1.6)
	elif pose == "spawn" and _t > 0.14:
		draw_line(Vector2(4, 45), Vector2(9, 45), ink, 1.6)
		draw_line(Vector2(31, 45), Vector2(36, 45), ink, 1.6)
