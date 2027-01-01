# Playing with friends

The [plan](https://claude.ai/artifact/LqH7ryE4aKywowevZ6vejE) says why. This says what is there, how to run it, and which numbers are guesses.

## Run it on your computer

1. `tools/build.sh server`, or take the zip for your computer from `build/server`.
2. Open `wrong-way-server`. It brings its own PostgreSQL, and shows an address and a code to scan.
3. Scan it with phones on the same Wi-Fi. "play in the browser" needs nothing else. "open the app" tells a test build of the app where the server is.

Everything is kept in `~/wrong-way-data`. Friends can play only on that Wi-Fi and while the window is open. An account belongs to the server's address, so if the router gives the computer another one, phones ask for a name again. A fixed address in the router prevents that.

## Run it for free, for testing

[Render](https://render.com/docs/free) runs the program and [Neon](https://neon.com/pricing) keeps the database, both in Singapore, and neither asks for a card.

1. In Neon, make a project with PostgreSQL 18 in AWS Singapore. Press "Connect", turn connection pooling off, and copy the address that starts with `postgresql://`.
2. Open [this link](https://render.com/deploy?repo=https://github.com/Asif-Faizal/Wrong-Way/tree/hosting), and paste the address for `DATABASE_URL`. `server/deploy/render.yaml` says the rest.
3. The game is at the address that Render shows. Build the app for it with `SERVER=https://that-address tools/build.sh apk`.

A new version: `tools/build.sh host && git push -f origin hosting`. Render builds it by itself only if your GitHub account is connected to it. Otherwise press "Manual Deploy", then "Deploy latest commit", on the service's page.

What free means here: the server sleeps after 15 minutes without players and needs about a minute to wake, which the app waits for. Render may restart it at any time, and a race that is running is then lost. Accounts, friends and scores are safe in Neon. 750 hours and 5 GB out a month are included; the browser version costs about 15 MB for each new phone. Neon includes 1 GB, 100 compute hours and 5 GB out a month, and sleeps by itself.

Do not use Render's own free PostgreSQL: it is deleted after 30 days.

## Accounts

Playing online takes a Google account on Android and in the browser, and a Google or Apple account on iPhone. The first start of the app offers it, with a skip; the levels never need it. A server on your own computer only asks for a name.

It is off, and a name is enough, until `server/signin/ids.env` has the client ids. To get them:

1. In the [Google Cloud console](https://console.cloud.google.com/auth/clients) make a project, and three clients. **Web application**, with the server's address as an authorized JavaScript origin. **Android**, with the package `com.ragebaitlabs.wrong_way` and the SHA-1 of the key that signs the app (`keytool -list -v -keystore ~/.android/debug.keystore -storepass android`). Google Play signs with a key of its own, so a store release needs a second Android client. **iOS**, with the bundle id `com.ragebaitlabs.wrongWay`.
2. Press "Publish app" under Audience, or only people on the test list can sign in. Nothing beyond the basic identity is asked for, so Google has nothing to review.
3. Put the web and the iOS id into `ids.env`. They are not secret. The Android one is used by Google alone. Then build the app and the server again.

Apple needs the paid developer membership and the "Sign in with Apple" capability on the app's id, which Xcode adds when it signs the app.

The phone gets a token from Google or Apple and sends it to `POST /v1/sign-in`. The server checks its signature, age, issuer and app, and keeps only the number in it (`identities`), never the email address or name. Somebody who played as a guest before signs in and stays the same player. Once accounts are on, apps older than build 17 are asked to update.

Before the App Store: Apple wants an app to take back its sign-in when an account is deleted. That needs a key from the developer account on the server. Until then the delete page says how to do it by hand.

## Run it on a rented server

With Docker, a domain that points at the server, and a build from `tools/build.sh server`:

```
cd server/deploy && cp example.env .env   # fill it in
docker compose up -d --build
```

That is the program, PostgreSQL 18, https and a backup every night in `server/deploy/backups`. Build the app with `SERVER=https://your-domain tools/build.sh apk`. To restore: `pg_restore -h ... -U wrongway -d wrongway --clean file.dump`.

One program does everything until it is too small. Then run some with `ROLE=api` and some with `ROLE=room`, one Valkey for `VALKEY_URL`, and give each room server its own `ROOM_URL` and `SERVER_ID`.

| Setting | |
|---|---|
| `DATABASE_URL` | PostgreSQL. Without it the program brings its own |
| `SECRET` | At least 32 characters. The same on every server |
| `PUBLIC_URL` | The address in invite links |
| `ROLE`, `VALKEY_URL`, `ROOM_URL`, `SERVER_ID` | For more than one server |
| `TRUST_PROXY=1` | Behind a proxy that sets `X-Forwarded-For` |
| `MIN_APP` | Older apps are asked to update. `appNumber` in `app/lib/build_info.dart` |
| `MAX_PER_ADDRESS` | Players from one internet address, 200 |
| `CONTACT`, `STORE_URL`, `APP_CERTIFICATES` | For the web pages, and for links that open the app |
| `GOOGLE_SITE_VERIFICATION` | The code from Search Console's HTML tag. Google wants it before it shows the game's name and logo |
| `GOOGLE_WEB`, `GOOGLE_IOS`, `APPLE_APP` | Instead of `server/signin/ids.env` |
| `PORT`, `METRICS_ADDR`, `DATA_DIR` | 8080, off, `~/wrong-way-data` |

`wrong-way-server admin reports` lists reported names. `admin reset-name`, `admin done` and `admin delete` deal with them. Stopping the program lets races end first; a second Ctrl+C does not wait.

## How it is built

| Where | What |
|---|---|
| `server/race/` | The rules, random tracks, the lobby and bots. No sockets, 60 steps a second, everything on tiles |
| `server/room/` | One goroutine per room: lobby, countdown, race, results, coming back after a lost connection |
| `server/play/` | The sockets, and which rooms this server has |
| `server/directory/` | Which server has which room, who is online, invites. In memory, or in Valkey |
| `server/store/` | PostgreSQL: accounts, friends, blocks, reports, matches by month |
| `server/signin/` | Checks Google's and Apple's tokens |
| `server/api/` | Accounts, friends, invites and rooms over https |
| `server/pages/` | Invite, rules, privacy and delete pages, and the browser version |
| `app/lib/online/`, `friends_screen.dart`, `room_screen.dart` | Everything around a room |
| `game/race/` | The lobby, the race and the results on the phone |

The app asks the API for a room and gets an address and a signed ticket. The game opens the socket with them. Phones send swipes and throws, never positions. The rules exist once, in Go. The phone only guesses its own next step and is corrected.

A phone says what its player wears when it joins (`look`). The server passes it on without knowing what it means, and each phone leaves out what it does not know. Somebody who wears nothing gets one of the five plain outfits, so four white figures can still be told apart.

The levels never use the network. No request is made before somebody opens "with friends".

## Rules that are guesses

| Rule | Now |
|---|---|
| Lobby | Two doors, and only one is a door. Everybody at the right one for 3 s starts the race. After 30 s the host can start without the slow ones |
| Track | About 310 rows, six stretches, five shut doors that open 8 s after the first arrival. Always possible to finish, even with every cracked tile and trapdoor gone |
| Falling | Back after 2 s at the last line, then 5 s of blinking. While you blink no power touches you, and you walk through people. Traps still work |
| After a hit | 4 s safe, so effects never stack |
| Powers | left is right (3 s), lag (half a second, for 4 s), wall (3 tiles, 4 s), trade places |
| Throws | Straight, 7 tiles, 10 tiles a second. A miss waits on the floor, except a wall, which goes up where it lands |
| Boxes | Back after 6 s. Whoever is last gets two powers. The host picks polite, normal or rude |
| Left behind | More than 32 rows behind the next player drops you in just behind them |
| End | 20 s after the first one out |
| Points | 10, 7, 5, 3, 2, 1. The first to 30 wins the evening |
| Lost connection | Asleep for 30 s in a race, 3 minutes in the lobby, then out |
| Invites | One per friend per minute. They go away after a while and only show while the game is open |

## Tests

- `cd server && go test ./...`: rules, 3,000 random tracks, rooms. With `TEST_DATABASE_URL` and `TEST_VALKEY_URL` also accounts and friends.
- `tools/build.sh server && node tools/e2e/friends.test.cjs [pictures]`: two phone browsers sign up, meet, become friends and race. Add `full` to play to the end.
- `wrong-way-server load -rooms 1000 -players 4`: how much a server can take. On 2026-12-30 one 4-core machine that also played the 4,000 players kept about 99.6% of the steps on time, with 1.2 cores and 460 MB for the server.

## Not here yet

Moving walls, spikes, ice, doors in rings, hidden floor, the fake finish and five more powers. Invites while the game is closed: they need a Firebase account that only the owner can make. The privacy and rules pages are drafts that somebody should read before a release.
