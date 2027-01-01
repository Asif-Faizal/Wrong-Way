#!/usr/bin/env bash
# Usage: tools/build.sh sync|routes|test|web|apk|ios|server|host
#   sync  copy the level catalog and the skins into the Flutter app
#   routes  solve changed levels again for the hints, into game/levels/routes.json
#   test  Godot logic tests, proof of every level, a playthrough, Dart analysis and Flutter tests
#   web   playable browser build in build/preview
#   apk   Android playtest build in build/wrong-way-playtest.apk
#   ios   iPhone app, on a Mac. "ios" for the simulator, "ios phone" for a signed one
#         GAME=folder uses a game exported elsewhere, so the Mac needs no Godot
#   server  the multiplayer server with its database, one zip per computer in build/server
#         SERVER_FOR=linux/amd64 builds only that one
#   host  the same, as one commit on the local branch hosting, for a free host
# Needs Godot 4.8 (GODOT=path to override) with its export templates, and Flutter.
# The server needs Go as well. SERVER=https://... puts its address into web and apk.
set -euo pipefail
cd "$(dirname "$0")/.."
GODOT=${GODOT:-godot}
BUILD=${BUILD:-0.8.3-$(git rev-parse --short HEAD 2>/dev/null || echo dev)}
DEFINES=(--dart-define=LAB=true "--dart-define=BUILD=$BUILD" "--dart-define=SERVER=${SERVER:-}")
# Who may sign people in. Not secret.
. server/signin/ids.env
DEFINES+=("--dart-define=GOOGLE_WEB=$GOOGLE_WEB" "--dart-define=GOOGLE_IOS=$GOOGLE_IOS")
# Links to this address open the app.
host=${SERVER:-} host=${host#*://}
[ -z "${SERVER:-}" ] || export INVITE_HOST=${host%%[:/]*}
POSTGRES=18.3.0

sync() { cp game/levels/catalog.json app/assets/catalog.json; cp game/skins/skins.json app/assets/skins.json; }

import_game() { "$GODOT" --headless --path game --import >/dev/null 2>&1; }

# The browser version of the app goes into the program, big files compressed.
pack_web() {
	SERVER='' "$0" web
	web=server/web
	find "$web" -mindepth 1 ! -name .gitignore -delete
	cp -R build/preview/. "$web"
	find "$web" -type f -size +20k ! -name '*.png' ! -name '*.gz' -exec gzip -9 {} +
}

case "${1:-}" in
sync) sync ;;
routes)
	import_game
	# One world per core at most: a few levels take a minute.
	out=$(mktemp -d)
	for w in 1 2 3 4 5 6 7 8 9 10; do echo $w; done | xargs -P "$(nproc 2>/dev/null || sysctl -n hw.ncpu)" -I{} \
		sh -c '"$0" --headless --path game -s tests/make_routes.gd -- {} >"$1/{}" 2>&1' "$GODOT" "$out" || bad=1
	cat "$out"/* | grep -E "^(FAIL|SCRIPT ERROR)" || true
	[ -z "${bad:-}" ]
	{ echo '{'; cat "$out"/* | sed -nE 's/^ROUTE ([^ ]+) (.*)$/ "\1": \2,/p' | sort | sed '$s/,$//'; echo '}'; } >game/levels/routes.json
	rm -rf "$out"
	;;
test)
	import_game
	# Independent parts, side by side. Every line and any failure is shown.
	out=$(mktemp -d)
	pids=()
	part() { local name=$1; shift; "$@" >"$out/$name" 2>&1 & pids+=($!); }
	part logic "$GODOT" --headless --path game -s tests/run_tests.gd
	part first-frame "$GODOT" --headless --path game -s tests/first_frame.gd
	for w in 1 2 3 4 5 6 7 8 9 10; do part "levels-$w" "$GODOT" --headless --path game -s tests/check_levels.gd -- $w; done
	for w in 1 2 3 4 5 6 7 8 9 10; do part "play-$w" "$GODOT" --headless --path game --fixed-fps 60 -s tests/playthrough.gd -- $w; done
	bad=0
	for p in "${pids[@]}"; do wait "$p" || bad=1; done
	cat "$out"/* | grep -E "^(playthrough|levels|first frame|FAIL|SCRIPT ERROR|[0-9]+ checks)" || true
	rm -rf "$out"
	[ $bad = 0 ]
	(cd app && flutter analyze && flutter test)
	# With TEST_DATABASE_URL (an empty PostgreSQL) the accounts are tested as well.
	(cd server && go vet ./... && go test ./...)
	;;
web)
	sync
	import_game
	rm -rf build/preview
	(cd app && flutter build web --release --no-web-resources-cdn --no-wasm-dry-run --pwa-strategy=none \
		-o ../build/preview "${DEFINES[@]}")
	# Relative base, so the build works from any folder.
	sed -i.bak 's#<base href="/">#<base href="./">#' build/preview/index.html && rm build/preview/index.html.bak
	mkdir -p build/preview/game
	"$GODOT" --headless --path game --export-release Web ../build/preview/game/index.html
	# Debug symbols and renderers this build never loads.
	(cd build/preview && rm -rf canvaskit/{skwasm*,wimp*,webparagraph} flutter_service_worker.js \
		game/index.png game/index.apple-touch-icon.png && find . \( -name '*.symbols' -o -name '*.map' \) -delete)
	;;
apk)
	sync
	import_game
	assets=app/android/app/src/main/assets
	[ "${ANDROID_ABI:-arm64-v8a}" = x86_64 ] && target=android-x64 || target=android-arm64
	rm -rf "$assets" && mkdir -p "$assets" build
	"$GODOT" --headless --path game --export-pack Android ../build/game.zip
	# -DD: the export dates every file the same, and Gradle then misses an edit
	# that keeps a file's size, such as "turn": 5 to 2.
	unzip -q -DD build/game.zip -d "$assets"
	(cd app && flutter build apk --release --target-platform "$target" "${DEFINES[@]}")
	cp app/build/app/outputs/flutter-apk/app-release.apk build/wrong-way-playtest.apk
	;;
ios)
	sync
	game=app/ios/Runner/game
	rm -rf "$game" && mkdir -p "$game" build
	if [ -n "${GAME:-}" ]; then
		cp -R "$GAME/." "$game"
	else
		import_game
		"$GODOT" --headless --path game --export-release Web "../$game/index.html"
	fi
	rm -f "$game"/index.png "$game"/index.apple-touch-icon.png
	# Google's answer comes back to the client id, written backwards.
	scheme=${GOOGLE_IOS%.apps.googleusercontent.com}
	echo "${GOOGLE_IOS:+GOOGLE_IOS_SCHEME = com.googleusercontent.apps.$scheme}" >app/ios/Flutter/SignIn.xcconfig
	[ "${2:-}" = phone ] && how=(--release) || how=(--simulator --debug)
	(cd app && flutter build ios "${how[@]}" "${DEFINES[@]}")
	;;
server)
	pack_web
	for to in ${SERVER_FOR:-darwin/arm64 darwin/amd64 windows/amd64 linux/amd64}; do
		os=${to%/*} arch=${to#*/} ext=
		[ $os = windows ] && ext=.exe
		out=build/server/wrong-way-server-$os-$arch
		rm -rf "$out" && mkdir -p "$out/database"
		(cd server && CGO_ENABLED=0 GOOS=$os GOARCH=$arch go build -trimpath -ldflags="-s -w" -o "../$out/wrong-way-server$ext" .)
		# PostgreSQL for the same computer, so that the first start needs no internet.
		db=embedded-postgres-binaries-$os-$arch
		[ $to = darwin/arm64 ] && db+=v8
		jar=build/cache/$db-$POSTGRES.jar
		if [ ! -f "$jar" ]; then
			mkdir -p build/cache
			from=https://repo1.maven.org/maven2/io/zonky/test/postgres/$db/$POSTGRES/$db-$POSTGRES.jar
			curl -fsSL --retry 5 --retry-delay 5 -o "$jar.part" "$from"
			[ "$(curl -fsSL --retry 5 --retry-delay 5 "$from.sha256")" = "$( (sha256sum "$jar.part" 2>/dev/null || shasum -a 256 "$jar.part") | cut -d' ' -f1)" ] ||
				{ echo "$jar is not what its checksum says"; exit 1; }
			mv "$jar.part" "$jar"
		fi
		unzip -p "$jar" '*.txz' >"$out/database/$db-$POSTGRES.txz"
		cp server/READ-ME.txt "$out/"
		(cd build/server && rm -f "$(basename "$out").zip" && zip -qr "$(basename "$out").zip" "$(basename "$out")")
	done
	;;
host)
	# One commit with the server and the browser version, for a host that builds
	# from Git. It never goes into main, where 18 MB a build would pile up.
	pack_web
	index=$(mktemp -u)
	export GIT_INDEX_FILE=$index
	git --work-tree=server add -A .
	git --work-tree=server add -f -A web
	cp server/deploy/render.yaml "$index.yaml"
	git update-index --add --cacheinfo "100644,$(git hash-object -w "$index.yaml"),render.yaml"
	tree=$(git write-tree)
	rm -f "$index" "$index.yaml"
	unset GIT_INDEX_FILE
	git branch -f hosting "$(git commit-tree "$tree" -m "Server and browser version $BUILD, made by tools/build.sh host")"
	echo "now: git push -f origin hosting"
	;;
*)
	sed -n '2,15p' "$0"
	exit 1
	;;
esac
