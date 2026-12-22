class_name Rules
extends RefCounted
## Turns what the player asked for into what the game will try to do.
##
## Every move goes through the same steps in the same order, before any
## collision check:
##   1. lag     the swipe waits in Sim's queue for the level's delay
##   2. swap    left and right trade places
##   3. turn    "up on the screen" becomes a direction on the turned maze
## Each step works on screen directions except the last, so rules combine
## without knowing about each other.

const DIRS := {
	"up": Vector2i.UP, "down": Vector2i.DOWN, "left": Vector2i.LEFT, "right": Vector2i.RIGHT,
}

var reversed := false
var turns := 0  # clockwise quarter turns, 0 to 3


func reset() -> void:
	reversed = false
	turns = 0


func toggle_reverse() -> void:
	reversed = not reversed


## Screen direction after the rules that change what the swipe means.
func on_screen(dir: Vector2i) -> Vector2i:
	return -dir if reversed and dir.x != 0 else dir


## Screen direction to maze direction.
func to_maze(dir: Vector2i) -> Vector2i:
	for i in turns:
		dir = Vector2i(dir.y, -dir.x)
	return dir


func transform(dir: Vector2i) -> Vector2i:
	return to_maze(on_screen(dir))
