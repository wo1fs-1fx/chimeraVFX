#!/usr/bin/env bash
#
# test.sh — builds the tests once, then runs the suites side by side: project model, rendering (with a check of every effect's
# settings, presets and shader), agent commands, handles on the picture.
#
#   scripts/test.sh                 everything
#   scripts/test.sh VFXCoreTests    one part: a target, a suite or a test (LibraryTests/nothingTwice)
#
# SCRATCH=folder keeps the build somewhere else than .build; JOBS=4 limits how much of the machine building takes.
set -uo pipefail
cd "$(dirname "$0")/.."

FLAGS=()
[ -n "${SCRATCH:-}" ] && FLAGS+=(--scratch-path "$SCRATCH")
[ -n "${JOBS:-}" ] && FLAGS+=(-j "$JOBS")
PARTS=("$@")
[ ${#PARTS[@]} -eq 0 ] && PARTS=(VFXCoreTests VFXRenderTests VFXAgentTests ChimeraVFXAppTests)

swift build ${FLAGS[@]+"${FLAGS[@]}"} --build-tests 2>&1 | grep -E "error:|Build complete" | tail -20
[ "${PIPESTATUS[0]}" -eq 0 ] || { echo "The build failed."; exit 1; }
BIN="$(swift build ${FLAGS[@]+"${FLAGS[@]}"} --show-bin-path)"

# "swift test" runs one at a time per build folder, so with the command line tools the runner is started directly.
HELPER="$(xcode-select -p)/usr/libexec/swift/pm/swiftpm-testing-helper"
BUNDLE="$BIN/chimeraVFXPackageTests.xctest/Contents/MacOS/chimeraVFXPackageTests"
run() {
	if [ -x "$HELPER" ]; then "$HELPER" --test-bundle-path "$BUNDLE" --testing-library swift-testing --filter "$1"
	else swift test ${FLAGS[@]+"${FLAGS[@]}"} --skip-build --filter "$1"; fi
}

LOGS="$(mktemp -d)"
trap 'rm -rf "$LOGS"' EXIT
PIDS=()
for i in "${!PARTS[@]}"; do run "${PARTS[$i]}" > "$LOGS/$i" 2>&1 & PIDS+=($!); done

FAILED=0
for i in "${!PARTS[@]}"; do
	p="${PARTS[$i]}"
	if wait "${PIDS[$i]}"; then
		echo "ok      $p: $(grep "Test run with" "$LOGS/$i" | tail -1 | sed 's/^[^A-Za-z0-9]*//')"
	else
		FAILED=1
		echo "FAILED  $p"
		grep -E "✘|error:|recorded an issue" "$LOGS/$i" | head -40
		grep -qE "Test run with" "$LOGS/$i" || tail -15 "$LOGS/$i"      # it crashed
	fi
done
exit $FAILED
