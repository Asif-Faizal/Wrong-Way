# Level files (schema 1)

One JSON file per level in `game/levels/`, named by its id. List it in `catalog.json`, then run `tools/build.sh sync`.

| Field | Meaning |
|---|---|
| `schema_version` | 1 |
| `level_id`, `world_id`, `code`, `name` | Stable id, and what players see |
| `content_version` | Raise it when the layout changes |
| `mechanics` | Any of `reverse_controls`, `fake_exit`, `moving_walls` |
| `objective` | `{"type": "reach_exit"}` |
| `par` | Fewest moves. Tests check it |
| `mischief` | `false` for a level with no lines |
| `map` | Rows of equal length, see below |
| `walls` | `id`, `path` (cells, looping), `beat` (seconds, 0.25 to 10), `start` (index in path) |

Tiles: `#` wall, `.` floor, `_` gap, `P` start, `X` real exit, `E` fake exit, `R` swap left and right.

A bad file is refused with a reason, for example "map needs exactly one real exit 'X', found 2".
