# Wrong Way

A mobile puzzle game by ragebait labs. One rule: reach the exit. The game would rather you didn't.

A Flutter app hosts a Godot 4.8 game runtime. This is a playtest build: ten worlds with 128 levels, seventeen mechanics, and a Mechanic Lab for rating them.

| Folder | What it is |
|---|---|
| `app/` | Flutter app: title, menu, world map, settings, Mechanic Lab, saved progress and feedback |
| `app/android/.../GameSurface.kt` | Hosts Godot on Android and carries messages |
| `game/` | Godot project: board, rules, mischief, character, levels |
| `server/` | Go server for [playing with friends](docs/multiplayer.md) |
| `tools/` | Build script, browser end-to-end test, sound generator |
| `docs/` | Design, message contract, level format, [skins](docs/skins.md), platform status, decisions, [playtest guide](docs/playtest-checkpoint-b.md) |

## Build and test

Needs Flutter 3.50, Godot 4.8 with export templates and, for Android, the Android SDK. Android builds are for 64-bit ARM phones; `ANDROID_ABI=x86_64` makes one for an x86 emulator.

```
tools/build.sh test   # Godot logic tests, a playthrough of every level, Dart analysis, Flutter tests
tools/build.sh web    # playable browser build in build/preview
node tools/e2e/preview.test.cjs   # plays the browser build (needs Playwright)
tools/build.sh apk    # Android playtest build
```

To run a level without the app: `godot --path game -- --level=w01_l07` (arrow keys or mouse swipes).
