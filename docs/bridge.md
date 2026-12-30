# Messages between Flutter and Godot (protocol 1)

JSON text both ways: `{"v": 1, "type": "...", "session": "...", "payload": {}}`. No per-frame traffic.

`session` is made by Flutter for each `load_level` and `open_race`. A command for another session is refused with `runtime_error` / `stale_command`. Flutter ignores events for a session it has left.

## Flutter to Godot

| Command | Payload |
|---|---|
| `initialize_game` | `settings` |
| `load_level` | `level_id`, `params` (lab values: `beat`, `show`, `open`, `delay`, `turn`), `nav` (buttons for the results card: `id`, `label`, `primary`), `insets` (`top`, `bottom`: system bars as parts of the screen height), `help` where help is on offer: the same as `update_help` |
| `start_level`, `pause_game`, `resume_game`, `restart_level` | none |
| `update_game_settings` | any of `dpad`, `haptics`, `effects` (0 to 1), `reduce_motion`, `look` (what the character wears, slot to id, see [skins](skins.md)) |
| `update_help` | `favours` (the balance), `marks` (`""`, `some` or `all`: how much of the route is paid for), `options` (`id`: `some`, `all` or `skip`, and `cost`), sometimes `granted` (the `id` just paid for) or `earned` (favours from this clear) |
| `open_race` | `url` and `ticket` of a room, `friends` (`id`, `name`, `online`), `insets`. The game holds the connection to the room itself |
| `race_friends`, `race_note` | `friends` again when they change; `text`, one line to show |
| `race_back` | none. Android's Back: asks before leaving |
| `set_debug_options` | `overlay` (debug builds only) |
| `suspend_runtime` | none. Pauses and unloads the level; the runtime stays alive |

## Godot to Flutter

| Event | Payload |
|---|---|
| `runtime_ready` | `runtime_version`, `godot`, `protocol` |
| `level_loaded` | `level_id`, `code`, `name`, `content_version`, `par` |
| `level_started`, `level_restarted` | `run_id`, `attempt` |
| `level_failed` | `run_id`, `attempt`, `reason` (`fell`, `trapdoor`, `caught`, `flattened`, `shut`, `spiked`, `zapped`, `met`, `lost`: for `lost` the cell is the twin's), `cell`, `moves`, `seconds`, `line_id` |
| `level_completed` | `run_id`, `level_id`, `content_version`, `moves`, `par`, `retries`, `seconds`, `helped` (played with a marked route), `line_id` |
| `pause_state_changed` | `paused`, `reason` |
| `mechanic_event` | `mechanic`, `event`, `tick`, sometimes `visit` or `left` |
| `playtest_metrics` | `run_id`, `level_id`, `attempts`, `fails`, `bonks`, `seconds_played`, `lines`, `help_offered`, `help_used` |
| `help_requested` | `id`. Always answered with `update_help`, with `granted` or without |
| `race_opened` | none |
| `race_action` | `action`: `share` (`text`), `invite` (`player_id`, `name`, `code`), `add_friend`, `block` or `report` (`player_id`, `name`) |
| `navigation_requested` | `target`: a `nav` id, or `exit` |
| `runtime_error` | `code`, `message` |

A run keeps its `run_id` through retries until it is cleared. Flutter saves each `run_id` once. `playtest_metrics` can arrive several times for one run; the last one counts.

Error codes: `bad_message`, `bad_version`, `unknown_command`, `bad_payload`, `missing_session`, `stale_command`, `invalid_level`.

Tests in `app/test/app_test.dart` fail if the two sides stop agreeing on names or version.
