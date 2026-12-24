#!/usr/bin/env bash
#
# build-app.sh — builds dist/chimeraEDIT.app (native, no web view around it). The chimeraedit command-line tool in it, at
# Contents/Helpers/chimeraedit, is a link: the app's program is the tool when it is started under that name. (A zip of the app has to keep
# links, as ditto -c -k --keepParent does.)
#
#   scripts/build-app.sh            release build
#   CONFIG=debug scripts/build-app.sh
#
# SCRATCH=folder keeps the build somewhere else than .build; JOBS=4 limits how much of the machine building takes.
#
# Needs the Xcode Command Line Tools (swift, codesign). Signs ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(cat VERSION 2>/dev/null || echo 0.1.0)"
CONFIG="${CONFIG:-release}"
BUILD=(swift build -c "$CONFIG")
[ -n "${SCRATCH:-}" ] && BUILD+=(--scratch-path "$SCRATCH")
[ -n "${JOBS:-}" ] && BUILD+=(-j "$JOBS")

"${BUILD[@]}" --product ChimeraEditApp
BIN="$("${BUILD[@]}" --show-bin-path)"

APP="dist/chimeraEDIT.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/ChimeraEditApp" "$APP/Contents/MacOS/chimeraEDIT"
ln -s ../MacOS/chimeraEDIT "$APP/Contents/Helpers/chimeraedit"
sed "s/@VERSION@/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp Resources/AppIcon.icns Resources/Archivo.ttf Resources/Archivo-OFL.txt Resources/THIRD-PARTY.txt "$APP/Contents/Resources/"
cp Resources/chimera-card.json "$APP/Contents/Resources/"        # how the Chimera app finds chimeraEDIT and what its models may do with it
cp -R Resources/chimerafx "$APP/Contents/Resources/chimerafx"
cp -R Resources/chimera-head "$APP/Contents/Resources/chimera-head"
for doc in README.md AGENTS.md LICENSE; do [ -f "$doc" ] && cp "$doc" "$APP/Contents/Resources/"; done
[ "$CONFIG" = release ] && strip -x "$APP/Contents/MacOS/chimeraEDIT"

codesign --force --sign - --entitlements Resources/chimeraEDIT.entitlements "$APP"
codesign --verify --strict "$APP"
echo "built $APP ($VERSION, $(du -sh "$APP" | cut -f1 | tr -d ' '))"
