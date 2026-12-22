# Level files (schema 1)

One JSON file per level in `game/levels/`, named by its id. List it in `catalog.json`, then run `tools/build.sh sync`.

| Field | Meaning |
|---|---|
| `schema_version` | 1 |
| `level_id`, `world_id`, `code`, `name` | Stable id, and what players see |
| `content_version` | Raise it when the layout changes |
| `mechanics` | Any of `reverse_controls`, `fake_exit`, `moving_walls`, `invisible_path`, `temporary_passage`, `delayed_movement`, `rotating_maze`, `conditional_exit` |
| `objective` | `{"type": "reach_exit"}` |
| `par` | Fewest moves. Tests check it |
| `mischief` | `false` for a level with no lines |
| `map` | Rows of equal length, see below |
| `walls` | `id`, `path` (cells, looping), `beat` (seconds, 0.25 to 10), `start` (index in path) |
| `passages` | `id`, `cells`, `open` and `every` (seconds), `offset` (seconds before it first opens) |
| `show` | Seconds the hidden floor stays visible after stepping on `V` |
| `delay` | Seconds before a swipe lands |
| `turn` | Seconds between quarter turns |
| `hint` | One line shown until the first move |

Tiles: `#` wall, `.` floor, `_` gap, `P` start, `X` real exit, `E` fake exit, `R` swap left and right, `H` hidden floor, `V` eye that shows hidden floor, `S` switch for the exit.

A tile or field that belongs to a mechanic the level does not list is an error, and so is a listed mechanic with nothing in the level.

`catalog.json` also holds `worlds`, each with its levels in playing order.

A bad file is refused with a reason, for example "map needs exactly one real exit 'X', found 2".
