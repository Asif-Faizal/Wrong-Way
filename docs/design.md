# How the game works

Scope now: Stage 0 and Stage 1 up to Checkpoint A. The full plan is the "Wrong Way development plan".

## Fairness contract

The scenery may lie, the interface never does. The objective icon always matches the real exit, and a chip always appears when controls change. Both use the same drawing code as the board (`Palette.draw_exit_mark`, `Palette.draw_swap`).

## One move

```
swipe -> action -> rules (Rules.transform) -> collision -> move -> tile effect -> mischief -> message to Flutter
```

`game/core/` holds all of this and touches no nodes:

- `Sim` is the only authority on a run. It advances 60 fixed ticks a second, whatever the frame rate. Same inputs on the same ticks give the same result.
- Inside one tick, walls move first, then at most one queued action resolves.
- A move takes 8 ticks. Two more inputs can wait in the queue. Bumping into a wall costs no move.
- `Rules` changes what an input means. Up and down are never reversed.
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

These are prototypes. Milestone 5 moves them onto the full rules engine after Checkpoint A.
