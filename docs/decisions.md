# Decision log

| Date | Decision | Why |
|---|---|---|
| 2026-12-19 | Swipe is the control. The d-pad exists but is off until turned on. | Asif |
| 2026-12-19 | Timing is in seconds, on a fixed-tick clock. | Asif, for later multiplayer |
| 2026-12-19 | The player is an animated character, inside the game only. | Asif. Studio branding stays character-free |
| 2026-12-22 | Source lives in Asif-Faizal/Wrong-Way. | Asif |
| 2026-12-22 | Own bridge on the official Godot Android library, no third-party package. | `flutter_godot` on pub.dev is marked discontinued |
| 2026-12-22 | Godot stays alive and is shown or hidden over Flutter. | Only one Godot instance per process |
| 2026-12-22 | Added `navigation_requested` to the planned events. | The results card is drawn by Godot, but Flutter decides where to go |
| 2026-12-22 | One swipe is one tile, and it fires before the finger lifts. Turning a corner in one drag works. | To test at Checkpoint A |
| 2026-12-22 | A moving wall that lands on you is a fail ("flattened"). | The plan did not say. To test at Checkpoint A |
| 2026-12-22 | Two draft lines for walls: "the wall was on time." and "same wall. it remembers you." | Not in the approved list. Marked `draft` in `mischief.json` |
| 2026-12-22 | Browser build added for previews. | Quick playtests without installing. Not a release target |
| 2026-12-22 | Back pauses while playing. From a pause or results card it leaves. | Same rule in Flutter and Godot, since either can receive the key |
