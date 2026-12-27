# Platform status

Last updated 2026-12-22. "Proven" means it was run, not only written.

| | Browser preview | Android | iOS |
|---|---|---|---|
| Purpose | Quick playtests | First release target | Second release target |
| Godot embedding | Web export in an iframe | Official `org.godotengine:godot` library in a fragment over Flutter | Not started |
| Message contract | Same (`docs/bridge.md`) | Same | Planned to be the same |
| Status | Proven in Chromium, emulated phone | Runs on an emulator (Android 12). Asif has played the first build on Android | Research only |
| Touch, sound, background pause on a real phone | Not tested | Not tested | Not tested |
| Send to background and return | Simulated | Works on the emulator | Not tested |
| Call, lock screen, low memory | Not tested | Not tested | Not tested |

## Android

`MainActivity` is a `FlutterFragmentActivity` that also acts as the Godot host. Flutter renders to a texture so the game view can sit above it. One Godot engine is created behind Flutter during the splash, then shown or hidden. Minimum Android version is 7.0 (API 24), 64-bit ARM.

Checked on the emulator on 2026-12-22 with the release build: the game starts, messages pass both ways, swipes move the character, 1-03 clears in 11 of 11 moves and the result is saved, going to the background pauses, Back pauses and then leaves, and a second level reuses the same engine. That emulator has no visible screen and very slow graphics, so how it looks and how fast it runs are unknown.

Build 0.2.0, same day: installs over 0.1.0 and keeps its saved results, continues at the next level, 1-01 clears by swiping, and Back returns to the updated world map. The new mechanics were played in the browser build only.

One Godot engine per process, and it dies with its activity. Android can end or rebuild the activity and keep the process: Back before Android 12, a changed system theme or font, low memory. Up to 0.3.0 the next level was then a black screen, because the new activity got the dead engine. Now `MainActivity` ends the process when it is destroyed, ignores saved fragments, and sends the app to the background on Back. The game view is also kept out of sight until Godot is ready, so an early tap shows "loading" instead of black.

To check it on Android 12 or newer, with the app open: `adb shell cmd overlay enable com.android.theme.font.notoserifsource` rebuilds the activity. The app must restart and open a level.

The game view is hidden with `GONE`, never `INVISIBLE`. Godot draws under the window, through a hole that Android only recomputes during a layout. `INVISIBLE` on the container does not cause one, so up to 0.4.1 going from a level to the world map could leave the hole open: a black screen, with the map working unseen behind it.

Two settings that must stay:

- Code shrinking is off in release builds. It renames the bridge class and strips the annotation Godot looks for, and messages silently stop.
- `quit_on_go_back` is off in the Godot project. Otherwise Back shuts Godot down, and it cannot start again until the app restarts.

Before calling the bridge proven on Android: launch, play, fail, retry, finish and rate a level on a real phone; lock and unlock mid-level; switch apps and come back; press back in each state; launch ten levels in a row and watch memory.

## iOS

Godot can be built as a library since 4.6, but there is no official iOS embedding package. Two community projects show it working: `casa-games/GodotApple` (Godot 4.8 framework used by SwiftGodotKit) and `svge-ai/godot-embed-ios` (Godot 4.7.2; its README says it runs in the simulator and that the device build has not been run on a phone). Neither has been tried here.

Next step is a spike on a Mac with Xcode: show one level inside the Flutter app, send `start_level`, receive `level_completed`, pause on background, on a real iPhone. If that fails, the fallbacks are a custom Godot build or launching Godot as the main app with Flutter screens on top. Decide this before building content that depends on it.
