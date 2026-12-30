# How the game works

Scope now: Stages 0 and 1 with World 01, and nine more worlds that Asif asked for after playing it. The full plan is the "Wrong Way development plan".

## Fairness contract

The scenery may lie, the interface never does. The objective icon always matches the real exit, and a chip shows every rule that is in force: swapped controls, late moves, the time until the maze turns, a locked exit. The icon and the chips use the same drawing code as the board (`Palette`). A shut exit looks shut in both places.

## One move

```
swipe -> lag -> swap -> turn -> collision -> move -> tile effect -> mischief -> message to Flutter
```

`game/core/` holds all of this and touches no nodes:

- `Sim` is the only authority on a run. It advances 60 fixed ticks a second, whatever the frame rate. Same inputs on the same ticks give the same result.
- Inside one tick: walls move, passages open or shut, beams switch, the maze turns, then at most one queued action lands.
- Everything timed (walls, passages, turns) is worked out from the tick count alone, so nothing drifts and the solver can jump in time.
- A move takes 8 ticks. Two more inputs can wait in the queue. Bumping into a wall costs no move.
- `Rules` changes what an input means, always in the same order: left and right swap first, then the turned maze decides which way that is. Directions are what the player sees on the screen. Up and down are never reversed.
- `Mischief` reads events and picks at most one line from `levels/mischief.json`. It cannot change the board, so it cannot break a level.
- `Solver` searches with the real `Sim`, so a passing test means the level can be finished and its par is the true minimum.

## Run states

```
READY -> PLAYING <-> PAUSED
            |-> COMPLETED -> (retry: new run id) READY
            |-> FAILED    -> (tap: same run id, next attempt) READY
```

## Mechanics in this build

| Mechanic | Behaviour | Reset | Fails by |
|---|---|---|---|
| Reverse Controls | A swap tile flips left and right until the next swap tile. Chip always shown. | Off | Walking into a gap |
| Fake Exit | An EXIT block folds into a sign when stepped on. Never ends the level. | Unfolded | It cannot |
| Moving Walls | White blocks step along a path on a beat in seconds. A bar shows time left, corner marks show the next cell. | First cell, clock at 0 | The wall landing on you |
| Invisible Path | Some floor looks exactly like a gap. Stepping on the eye shows it for a few seconds. Tiles you have walked on stay visible. | Hidden | Guessing wrong and falling |
| Temporary Passage | Shutters open and shut on a clock. A bar shows the time left, open or shut. | Clock at 0 | The shutters closing on you |
| Delayed Movement | A swipe lands later. Arrows over the character show what is on its way. | Queue empty | Planning too late |
| Rotating Maze | The whole maze turns a quarter clockwise every few seconds. Signs stay upright. No move lands while it turns. | Upright | Moving the way that was right before |
| Conditional Exit | The exit is shut until every switch is pressed. Walking into it is a bump, not a fail. | Shut, switches up | It cannot |
| Cracked Floor | A cracked tile becomes a gap when you step off it. | Whole | Going back |
| Trapdoors | Looks like floor except for one thin line down the middle. Once opened it stays visibly open for later attempts. | Shut again, but shown | Not looking |
| Runaway Exit | Stepping on certain cells changes the maze: the exit walks away, walls appear, floor goes. Never the cell you stand on. Swipes made before the change are dropped, unless moves land late in that level. Chip after the first change. | As it was | Trusting what was there |
| Shadow | Repeats your steps a few moves behind. It moves only when you do. Chip always shown. | Not arrived | Turning back into it |
| Spikes | Come up on every third step, not on a clock. Tall is out now, short is out after your next step, dots are safe for two. Bumps do not count. | Step 0 | Miscounting |
| Beams | A line that switches on for part of every few seconds. A bar shows the time left, and the line brightens just before. | Clock at 0 | Standing in it, or walking in |
| Ice | You keep sliding until other floor, a wall or a shut exit. One move, however far. | | Sliding into something |
| Doors | Walk into one, come out of the next in its ring. The mark says which doors belong together, not where each one goes. | | They cannot |
| Twin | Moves when you do, with left and right swapped, or with everything opposite. Bumps are not copied. It presses switches, slides and uses doors. Chip always shown. | At its start | Losing it, or meeting it |

## Worlds 02 to 05

Twelve levels each, harder than World 01 from the start. A world opens when the one before it is finished.

| World | New trick | The idea |
|---|---|---|
| 02 trust issues | Cracked floor, trapdoors | The floor is not on your side |
| 03 it moves | Runaway exit, changing walls | The exit is not on your side |
| 04 it follows | Shadow | You are not on your side |
| 05 no. | None, everything mixed | |

## Worlds 06 to 10

Twelve levels each.

| World | New trick | The idea |
|---|---|---|
| 06 more maze | Spikes, beams | Count, and wait |
| 07 no brakes | Ice | You only choose the direction |
| 08 wrong door | Doors in rings | The way in is not the way out |
| 09 the other one | Twin | Two characters, one swipe |
| 10 sorry | None, everything mixed | |

Most of these maps came from a search over random mazes that keeps the ones with the longest forced route and the fewest ways through. `check_levels.gd` then proves each with the real rules, like every other level.

## World 01

Twenty levels in `catalog.json` order. Each mechanic gets an introduction, then a twist, then a combination. A level opens when the one before it is cleared. 1-01 says "swipe up." and nothing else is explained. 1-20 has its exit right behind the start, shut until both switches at the far end are pressed.

## Help and favours

`Help` offers help in a level after 3 fails, 90 seconds or three times par in moves. Then "ask a favour" is on the fail card and the pause card. A level where nothing can kill you says once that help is under pause.

| Help | Favours | What it does |
|---|---|---|
| A nudge | Free, one per level | One true line from `levels/nudges.json`, about what goes wrong most |
| Some of the way | 1 | A new attempt with the first third of the route marked |
| All of the way | 2, or 1 after the first third | A new attempt with the whole route marked |
| Skip | 3 | The next level opens. This one stays uncleared |

The next three cells are numbered on the board. Leaving the route hides the numbers until the next attempt. They say where, not when. A paid route stays until the level is cleared. Hints are interface, so they never lie.

Flutter keeps the balance (`Store`): 3 to start, 1 for every 4 levels cleared the first time, 9 at most. Godot asks, Flutter decides. A level cleared with a marked route counts, but gets no par line until it is cleared at par without one. There is no help in the Mechanic Lab.

`levels/routes.json` holds a route for every level, solved at a human pace and clear of beams. It can take a few moves more than par. Solving takes up to a minute for one level, so it is done with `tools/build.sh routes`, never on the phone.

## Dressing up

Looks only: no outfit changes a rule, and nothing worn reaches past its own tile, so it never hides a trap. The pet stands beside the character and does not jump after them into a gap. The shadow wears the same clothes in grey. The twin wears nothing, because it has to be the other one at a glance. How to add things: [skins](skins.md).

## Progress

Flutter keeps the best result per level, saved once per run. The Mechanic Lab can unlock every level for testers. **Start over** in settings forgets progress but keeps playtest data, for handing the phone to someone new.
