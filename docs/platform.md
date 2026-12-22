# Platform status

Last updated 2026-12-22. "Proven" means it was run, not only written.

| | Browser preview | Android | iOS |
|---|---|---|---|
| Purpose | Quick playtests | First release target | Second release target |
| Godot embedding | Web export in an iframe | Official `org.godotengine:godot` library in a fragment over Flutter | Not started |
| Message contract | Same (`docs/bridge.md`) | Same | Planned to be the same |
| Status | Proven in Chromium, emulated phone | Written, not compiled or run yet | Research only |
| Touch, sound, background pause on a real phone | Not tested | Not tested | Not tested |
| Lifecycle: call, lock screen, low memory | Not tested | Not tested | Not tested |

## Android

`MainActivity` is a `FlutterFragmentActivity` that also acts as the Godot host. Flutter renders to a texture so the game view can sit above it. One Godot engine is created on the first level and then shown or hidden. Minimum Android version is 7.0 (API 24), 64-bit ARM.

Before calling the bridge proven on Android: launch, play, fail, retry, finish and rate a level on a real phone; lock and unlock mid-level; switch apps and come back; press back in each state; launch ten levels in a row and watch memory.

## iOS

Godot can be built as a library since 4.6, but there is no official iOS embedding package. Two community projects show it working: `casa-games/GodotApple` (Godot 4.8 framework used by SwiftGodotKit) and `svge-ai/godot-embed-ios` (Godot 4.7.2; its README says it runs in the simulator and that the device build has not been run on a phone). Neither has been tried here.

Next step is a spike on a Mac with Xcode: show one level inside the Flutter app, send `start_level`, receive `level_completed`, pause on background, on a real iPhone. If that fails, the fallbacks are a custom Godot build or launching Godot as the main app with Flutter screens on top. Decide this before building content that depends on it.
