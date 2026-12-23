#!/usr/bin/env bash
#
# build-app.sh — builds dist/chimeraVFX.app (native, no web view around it) with the chimeravfx command-line tool inside it at
# Contents/Helpers/chimeravfx.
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

"${BUILD[@]}" --product ChimeraVFXApp
"${BUILD[@]}" --product chimeravfx
BIN="$("${BUILD[@]}" --show-bin-path)"

APP="dist/chimeraVFX.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/ChimeraVFXApp" "$APP/Contents/MacOS/chimeraVFX"
cp "$BIN/chimeravfx" "$APP/Contents/Helpers/chimeravfx"
sed "s/@VERSION@/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
cp Resources/AppIcon.icns Resources/Archivo.ttf Resources/Archivo-OFL.txt Resources/THIRD-PARTY.txt "$APP/Contents/Resources/"
cp -R Resources/chimerafx "$APP/Contents/Resources/chimerafx"
cp -R Resources/chimera-head "$APP/Contents/Resources/chimera-head"
for doc in README.md AGENTS.md LICENSE; do [ -f "$doc" ] && cp "$doc" "$APP/Contents/Resources/"; done
[ "$CONFIG" = release ] && strip -x "$APP/Contents/MacOS/chimeraVFX" "$APP/Contents/Helpers/chimeravfx"

codesign --force --sign - --entitlements Resources/chimeraVFX.entitlements --identifier engineering.chimera.vfx.cli "$APP/Contents/Helpers/chimeravfx"
codesign --force --sign - --entitlements Resources/chimeraVFX.entitlements "$APP"
codesign --verify --strict "$APP"
echo "built $APP ($VERSION, $(du -sh "$APP" | cut -f1 | tr -d ' '))"
