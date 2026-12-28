# Level files (schema 1)

One JSON file per level in `game/levels/`, named by its id. List it in `catalog.json`, then run `tools/build.sh sync`.

| Field | Meaning |
|---|---|
| `schema_version` | 1 |
| `level_id`, `world_id`, `code`, `name` | Stable id, and what players see |
| `content_version` | Raise it when the layout changes, and run `tools/build.sh routes` |
| `mechanics` | Any of `reverse_controls`, `fake_exit`, `moving_walls`, `invisible_path`, `temporary_passage`, `delayed_movement`, `rotating_maze`, `conditional_exit`, `crumbling_floor`, `trapdoors`, `rewrites`, `shadow`, `spikes`, `beams`, `ice`, `doors`, `twin` |
| `objective` | `{"type": "reach_exit"}` |
| `par` | Fewest moves. Tests check it |
| `mischief` | `false` for a level with no lines |
| `map` | Rows of equal length, see below |
| `walls` | `id`, `path` (cells, looping), `beat` (seconds, 0.25 to 10), `start` (index in path) |
| `passages` | `id`, `cells`, `open` and `every` (seconds), `offset` (seconds before it first opens) |
| `show` | Seconds the hidden floor stays visible after stepping on `V` |
| `delay` | Seconds before a swipe lands |
| `turn` | Seconds between quarter turns |
| `shadow` | How many moves behind you the shadow is, 2 to 8 |
| `doors` | Rings of doors, each a list of `D` cells. Walk into one and you come out of the next in its ring; the last leads to the first |
| `beams` | `id`, `cells` (a straight line), `on` and `every` (seconds), `offset` (seconds before it is first on) |
| `twin` | `mirror` (its left and right are swapped) or `opposite` (up and down too) |
| `rewrites` | Changes the maze makes to itself, see below |
| `hint` | One line shown until the first move |

Tiles: `#` wall, `.` floor, `_` gap, `P` start, `X` real exit, `E` fake exit, `R` swap left and right, `H` hidden floor, `V` eye that shows hidden floor, `S` switch for the exit, `C` cracked floor, `T` trapdoor, `I` ice, `D` door, `Q` where the twin starts, `1` `2` `3` spikes that are out after steps 1, 2 or 3 and every third step from there.

A tile or field that belongs to a mechanic the level does not list is an error, and so is a listed mechanic with nothing in the level.

## Rewrites

Each one happens at most once per attempt, when the player steps on one of its cells.

```json
{"id": "two", "after": "one", "at": [[2, 5], [3, 5]], "set": [[1, 2, "#"], [3, 2, "."]],
 "exit_to": [6, 3], "exit_leaves": "E", "line": "it's not personal."}
```

| Field | Meaning |
|---|---|
| `id` | Its name, unique in the level |
| `at` | Cells that set it off |
| `after` | Optional. Waits until that rewrite, listed above it, has happened |
| `set` | Optional. New tiles as `[x, y, tile]`: `#`, `.`, `_`, `C` or `I` |
| `exit_to`, `exit_leaves` | Optional. Where the real exit goes, and what it leaves: `.` (default), `#`, `_`, `C` or `E` |
| `line` | Optional. What the game says the first time, 46 characters at most |

A rewrite cannot change the cell it is set off from, a switch, a swap tile, an eye, a door, a spike tile, the twin's start, or a cell used by a wall, passage or beam. There is always exactly one real exit.

## Adding a world

No code is needed. Write the level files, add them to `levels` and a new entry in `worlds` in `catalog.json`, then run `tools/build.sh sync` and `tools/build.sh routes`. Check them with:

```
godot --headless --path game -s tests/check_levels.gd -- 11       # a whole world
godot --headless --path game -s tests/check_levels.gd -- w11_l03  # one level
```

It prints the true par and reports a level that cannot be finished, needs more than three swipes a second, or can leave the player stuck with no way to finish or fail. It also reports a level whose beams leave no time to react, or whose saved route no longer wins. Also add the world's size to `test_worlds_are_complete_and_in_order` and its number to the loops in `tools/build.sh`.

`catalog.json` also holds `worlds`, each with its levels in playing order.

A bad file is refused with a reason, for example "map needs exactly one real exit 'X', found 2".
