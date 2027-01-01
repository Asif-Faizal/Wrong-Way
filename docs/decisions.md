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
| 2026-12-22 | Fake exit, reverse controls and moving walls stay as they are. | Asif played the Android build and asked for the next stages |
| 2026-12-22 | Signs, the exit mark and the character stay upright when the maze turns. | The exit must keep matching the icon at the top |
| 2026-12-22 | Moves wait while the maze turns (0.4 s). | Otherwise a swipe could land in a direction nobody saw |
| 2026-12-22 | Bumping into a shut exit costs nothing. | A lock is information, not a trap |
| 2026-12-22 | The plan's "under par" line became "first try at par". | Par is the true minimum, so nobody can beat it |
| 2026-12-22 | A first launch skips the menu and opens 1-01. | To test at Checkpoint B |
| 2026-12-22 | No music setting. | There is no music yet |
| 2026-12-22 | The studio splash uses the supplied picture. Only the sparkle mark and the painted-in progress were removed; the logo and wordmark are untouched. | Asif |
| 2026-12-22 | The splash bar follows the real start of Godot, which now happens there instead of at the first level. The splash stays at least 1.8 s and at most 20 s; a tap skips it. | Asif asked for a working loading bar |
| 2026-12-22 | The splash has a sound, played by each platform itself, at the effects volume. Browsers stay silent until the page has been touched. | Asif |
| 2026-12-22 | World 01's other levels and the draft lines stay as they are. | Asif played them at Checkpoint B |
| 2026-12-22 | Nine new lines are drafts, marked in `mischief.json`. | Not in the approved list |
| 2026-12-22 | The maze turns every 4 s, not 8 (1-16, 1-17, 1-20). | Asif: 8 s came too late |
| 2026-12-22 | 1-20 rebuilt: 17 moves instead of 1, with a shut exit, two switches, swapped controls and the turning maze. | Asif: too easy |
| 2026-12-22 | A changed level (`content_version`) starts a new best result but stays cleared. | Old results do not compare |
| 2026-12-22 | World 01 stays as it is. New worlds get new kinds of mischief and traps. | Asif |
| 2026-12-22 | Four new worlds of 12 levels. | Asif did not give a number |
| 2026-12-22 | Every new level can be finished at three swipes a second, and never leaves you stuck with no way to fail. | Hard should mean thinking, not reflexes or hunting for the pause button |
| 2026-12-22 | An opened trapdoor stays visible until you leave the level. | The same one should only work once |
| 2026-12-22 | The new lines in worlds 02 to 05 are drafts. | Not in the approved list |
| 2026-12-23 | Five more worlds of 12 levels, with five new traps. The first 68 levels stay as they are. | Asif asked for more worlds, levels and traps, without a number |
| 2026-12-23 | Spikes count steps, not seconds. | A trap to think about, next to beams, which are about timing |
| 2026-12-23 | Losing the twin is a fail, but it does not have to reach the exit. | One objective in every level |
| 2026-12-23 | The new lines in worlds 06 to 10 are drafts, and the World 05 ending now hints that there is more. | Not in the approved list |
| 2026-12-28 | 2-10 turns every 2 s, not 5, so the first turn comes 2 s in. | Asif: the turn must come very early |
| 2026-12-28 | Every laser in 6-06 fires every 5 s, not 3, and the two side lasers fire together. It must work at two swipes a second, staying 0.3 s clear of each shot. | Asif could not dodge them. Our check assumed perfect timing |
| 2026-12-28 | The home screen shows all ten worlds with their progress, and one big continue button at the bottom. Settings is an icon. | Asif: the home menu should feel better to use |
| 2026-12-28 | Only someone who has not cleared a level sees the title. Everyone else goes from the splash to the home screen. | One tap less on every launch |
| 2026-12-28 | The top left of the home screen is empty on purpose. | Room for something like lives, if they come |
| 2026-12-28 | Lasers in 7-07, 8-10 and 10-03 fire every 3.5 s, not 2, by the same rule as 6-06. The level check now fails a level whose lasers leave no time to react. | The same fault as 6-06, not asked for by Asif |
| 2026-12-28 | Hints and skips are paid with favours, which are earned by playing. No lives in normal play: failing is how you learn here. Lives come later, in an optional replay of a finished world. | Asif approved the plan |
| 2026-12-28 | A hint always starts a new attempt. | In 26 levels at least 30% of the positions you can reach are already lost |
| 2026-12-28 | A paid route is kept when you leave the level, and is gone once it is cleared. | Nobody should pay twice for the same thing |
| 2026-12-28 | The nudges and "well done us." are drafts. | Not in the approved list |
| 2026-12-29 | Multiplayer is a race up a scrolling track, with thrown powers. No voting. | Asif |
| 2026-12-29 | One swipe is one tile in multiplayer too. | Asif: one control for both |
| 2026-12-29 | Race tracks are always random. A fall costs 2 s, then 5 s of blinking when no power can touch you. | Asif |
| 2026-12-29 | The rough race runs in the phone's browser, from a program on a computer on the same Wi-Fi. | Nothing to install or host before we know it is fun |
| 2026-12-30 | The full service: accounts without a password, friends, rooms, lobby, results. | Asif, after the rough race |
| 2026-12-30 | The server runs on Asif's own computer for now, as one program with its database inside. | Asif. It can move to a rented server with the same data |
| 2026-12-30 | The game holds the socket to a room, the app does everything else. | No per-frame traffic between the two |
| 2026-12-30 | Friends' invites are only seen while the game is open. | Push messages need a Firebase account |
| 2026-12-30 | The character can be dressed: hat, top, bottom, shoes, skin, trail, something in the hand and a pet. | Asif |
| 2026-12-30 | Skins may have colour. The board, the menus and the studio branding stay black and white. | Asif asked for skin colours, glow and glitter. The rest keeps the character easy to find |
| 2026-12-30 | Every skin is free from the start. | Not decided by Asif yet. Unlocking could come later, for example with favours |
| 2026-12-30 | The names of the skins are drafts. | Not in the approved list |
| 2027-01-01 | Tests with friends run on free hosting: Render and Neon, in Singapore. | Asif asked for a free host for one session a day. Koyeb wants a card and is not in Asia, Fly.io has no free plan, Render's own free database ends after 30 days |
