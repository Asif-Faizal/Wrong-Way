# Skins

`game/skins/skins.json` holds everything the character can wear. The game (`game/view/skins.gd`, `walker.gd`) and the app (`app/lib/skins.dart`, `walker.dart`) both draw from it, so one entry is all a new item needs. Then run `tools/build.sh sync`, which copies it into the app, and the tests, which check that it can be drawn, stays on its tile and can be seen on the floor.

To look at all of them: `godot --path game -s tests/skins_sheet.gd -- sheet.png`.

An id is saved on phones and sent to friends, so never change or reuse one.

## Slots

| Slot | Fields | Where 0, 0 is |
|---|---|---|
| `hat` | `parts`, `back` (behind the head) | The character: 40 wide, head at 20, 11 with radius 8, feet at y 45 |
| `top` | `body` (colour), `sleeves` (colour, `short` or `long`), `parts`, `back` | The character |
| `bottom` | `waist` (colour), `legs` (colour, `short` or `long`), `stripe`, `parts` | The character |
| `shoes` | `parts` for the right foot, `same` if the left one is not mirrored | The foot |
| `skin` | `fill`, `ink` (the face), `edge` (an outline, for dark ones), `parts` | The character |
| `trail` | `glow` (colours, newest first), `glitter` (colours) | |
| `hold` | `parts`, `sway` | The right hand, at 31, 33 when standing |
| `pet` | `parts` facing right, `gait` (`walk`, `hop`, `slide`, `fly`), `fly` (how high) | Its feet |

## Shapes

Text, drawn in order: a kind, a colour (`#rrggbb`, `#rrggbbaa`, `skin` or `ink`), then numbers. Angles are in degrees, clockwise from the right.

| | |
|---|---|
| `circle` | x y radius |
| `oval` | x y radius-x radius-y |
| `rect` | x y width height, corner radius if any |
| `poly` | x y x y ... |
| `pie` | x y radius from to |
| `line` | thickness x y x y ... |
| `arc` | thickness x y radius from to |
| `ring` | thickness x y radius-x radius-y |
