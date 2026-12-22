class_name Rules
extends RefCounted
## Turns what the player asked for into what the game will try to do.
## Prototype version of the rules engine: rules run in list order, before any
## collision check, and know nothing about input or rendering.

const DIRS := {
	"up": Vector2i.UP, "down": Vector2i.DOWN, "left": Vector2i.LEFT, "right": Vector2i.RIGHT,
}

var reversed := false


func reset() -> void:
	reversed = false


func toggle_reverse() -> void:
	reversed = not reversed


func transform(dir: Vector2i) -> Vector2i:
	if reversed and dir.x != 0:
		return -dir
	return dir
