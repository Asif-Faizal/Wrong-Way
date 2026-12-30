#!/usr/bin/env bash
# Usage: tools/build.sh sync|routes|test|web|apk|race
#   sync  copy the level catalog into the Flutter app
#   routes  solve changed levels again for the hints, into game/levels/routes.json
#   test  Godot logic tests, proof of every level, a playthrough, Dart analysis and Flutter tests
#   web   playable browser build in build/preview
#   apk   Android playtest build in build/wrong-way-playtest.apk
#   race  the rough multiplayer race: one server program per computer in build/race
# Needs Godot 4.8 (GODOT=path to override) with its export templates, and Flutter.
# The race needs Go instead of Flutter.
set -euo pipefail
cd "$(dirname "$0")/.."
GODOT=${GODOT:-godot}
BUILD=${BUILD:-0.5.0-$(git rev-parse --short HEAD 2>/dev/null || echo dev)}
DEFINES=(--dart-define=LAB=true "--dart-define=BUILD=$BUILD")

sync() { cp game/levels/catalog.json app/assets/catalog.json; }

import_game() { "$GODOT" --headless --path game --import >/dev/null 2>&1; }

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
	for w in 1 2 3 4 5 6 7 8 9 10; do part "levels-$w" "$GODOT" --headless --path game -s tests/check_levels.gd -- $w; done
	for w in 1 2 3 4 5 6 7 8 9 10; do part "play-$w" "$GODOT" --headless --path game --fixed-fps 60 -s tests/playthrough.gd -- $w; done
	bad=0
	for p in "${pids[@]}"; do wait "$p" || bad=1; done
	cat "$out"/* | grep -E "^(playthrough|levels|FAIL|SCRIPT ERROR|[0-9]+ checks)" || true
	rm -rf "$out"
	[ $bad = 0 ]
	(cd app && flutter analyze && flutter test)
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
race)
	import_game
	web=server/web
	find "$web" -type f ! -name .gitignore -delete
	"$GODOT" --headless --path game --export-release Race "../$web/index.html"
	rm -f "$web"/index.png "$web"/index.apple-touch-icon.png "$web"/index.icon.png
	gzip -9 "$web"/index.wasm "$web"/index.pck "$web"/index.js
	mkdir -p build/race
	for to in ${RACE_FOR:-darwin/arm64 darwin/amd64 windows/amd64 linux/amd64}; do
		ext=; [ "${to%/*}" = windows ] && ext=.exe
		(cd server && CGO_ENABLED=0 GOOS=${to%/*} GOARCH=${to#*/} go build -trimpath -ldflags="-s -w" -o "../build/race/wrong-way-race-${to%/*}-${to#*/}$ext" .)
	done
	;;
*)
	sed -n '2,11p' "$0"
	exit 1
	;;
esac
