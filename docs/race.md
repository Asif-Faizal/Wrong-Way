# The rough race

Phase 1 of the [multiplayer plan](https://claude.ai/artifact/LqH7ryE4aKywowevZ6vejE): is it fun? Four people, four phones, one Wi-Fi. No accounts, no friends list, no database.

## Play it

1. Run the program for your computer from `build/race`. It prints an address.
2. Open that address on each phone, or create a room on one and scan its code with the others.
3. Tap ready. The race starts when everyone has. Bots can fill empty places.

Swipe to move, one tile at a time, as in the levels. Hold a power, drag, let go to throw. A tap throws straight up. On a computer: arrow keys, and 1 and 2 to throw up.

The server adds one line per race to `races.jsonl`: how long it took, and each player's place, falls, throws and hits.

## How it is built

| Where | What |
|---|---|
| `server/race/` | The rules, random tracks and bots. No sockets, 60 ticks a second, everything on tiles |
| `server/room/` | One goroutine per room: lobby, countdown, race, results, coming back after a lost connection |
| `server/main.go` | Serves the page and the sockets. The page is packed into the program |
| `game/race/` | What a phone shows. It guesses your own next steps and is corrected by the server |

Phones send swipes and throws, never positions. The rules exist once, in Go. The phone only knows enough to guess a step.

## Rules that are guesses

| Rule | Now |
|---|---|
| Track | About 310 rows, six stretches, five shut doors that open 8 s after the first arrival. Always possible to finish, even with every cracked tile and trapdoor gone |
| Falling | Back after 2 s at the last line, then 5 s of blinking. While you blink no power touches you, and you walk through people. Traps still work |
| After a hit | 4 s safe, so effects never stack |
| Powers | left is right (3 s), lag (half a second, for 4 s), wall (3 tiles, 4 s), trade places |
| Throws | Straight, 7 tiles, 10 tiles a second. A miss waits on the floor, except a wall, which goes up where it lands |
| Boxes | Back after 6 s. Whoever is last gets two powers |
| Left behind | More than 32 rows behind the next player drops you in just behind them |
| End | 20 s after the first one out |

## Tests

`cd server && go test ./...` checks the rules, 3,000 random tracks and whole races between bots. `tools/build.sh race && node tools/e2e/race.test.cjs` plays a race to the end with four phone browsers; add `35` to stop after 35 seconds.

## Not here yet

Moving walls, ice, spikes, hidden floor, doors in rings, the fake finish, the other five powers, the walkable lobby, accounts, friends and the database.
