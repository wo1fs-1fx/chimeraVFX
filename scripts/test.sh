#!/usr/bin/env bash
#
# test.sh — builds the tests once, then runs every suite in a process of its own, several side by side: project model, keyframes,
# rendering (with a check of every effect's settings, presets and shader), media, export, agent commands, handles on the picture.
#
#   scripts/test.sh                              everything
#   scripts/test.sh TimelineTests MediaTests     some suites
#   scripts/test.sh LibraryTests/nothingTwice    one test
#   scripts/test.sh --slow                       everything, with how long each test took when it was over a second
#
# SCRATCH=folder keeps the build somewhere else than .build; JOBS=4 limits how much of the machine building takes; AT_ONCE=3 how many
# suites run at the same time; LIMIT=240 how many seconds a suite may take.
#
# Tests inside a suite run one after another. They wait for encoders and decoders, which need Swift's own threads to finish: many
# waiting tests at once take all of those, and then nothing ever ends.
set -uo pipefail
cd "$(dirname "$0")/.."

FLAGS=()
[ -n "${SCRATCH:-}" ] && FLAGS+=(--scratch-path "$SCRATCH")
[ -n "${JOBS:-}" ] && FLAGS+=(-j "$JOBS")
AT_ONCE="${AT_ONCE:-6}"
LIMIT="${LIMIT:-240}"
SLOW=0
PARTS=()
for a in "$@"; do if [ "$a" = "--slow" ]; then SLOW=1; else PARTS+=("$a"); fi; done
# The longest suites come first, so none of them is left alone at the end.
if [ ${#PARTS[@]} -eq 0 ]; then
	while read -r s; do PARTS+=("$s"); done < <(cat Tests/*/*.swift | grep -oE "(struct|class) [A-Za-z0-9]+Tests\b" | awk '{print $2}' | sort -u |
		awk '{ r = ($1 ~ /^(MediaTests|ForgivingTests|WrongTurnTests|RandomPictureTests|HeadTests|LibraryTests|EffectsInOrder[0-9]Tests|TransitionEnds[0-9]Tests|ExportTests)$/) ? 0 : 1; print r, $1 }' | sort | awk '{print $2}')
fi

swift build ${FLAGS[@]+"${FLAGS[@]}"} --build-tests 2>&1 | grep -E "error:|Build complete" | sort -u | tail -20
[ "${PIPESTATUS[0]}" -eq 0 ] || { echo "The build failed."; exit 1; }
BIN="$(swift build ${FLAGS[@]+"${FLAGS[@]}"} --show-bin-path)"

# "swift test" runs one at a time per build folder, so with the command line tools the runner is started directly.
HELPER="$(xcode-select -p)/usr/libexec/swift/pm/swiftpm-testing-helper"
BUNDLE="$BIN/chimeraEDITPackageTests.xctest/Contents/MacOS/chimeraEDITPackageTests"
LOGS="$(mktemp -d)"
trap 'rm -rf "$LOGS"' EXIT

run() {     # suite, log
	local start=$SECONDS pid
	# A suite's name is the end of a word: RenderTests is not EditRenderTests.
	local want="\\.$1(\$|/)"
	case "$1" in */*) want="\\.${1%%/*}/${1#*/}" ;; EditCoreTests|EditRenderTests|EditAgentTests|ChimeraEditAppTests) want="^$1\\." ;; esac
	# (No test touches what belongs to the person who runs it.)
	export CHIMERAEDIT_HOME="$LOGS/home-$(basename "$2")"
	if [ -x "$HELPER" ]; then "$HELPER" --test-bundle-path "$BUNDLE" --testing-library swift-testing --no-parallel --filter "$want" > "$2" 2>&1 &
	else swift test ${FLAGS[@]+"${FLAGS[@]}"} --skip-build --no-parallel --filter "$want" > "$2" 2>&1 & fi
	pid=$!
	while kill -0 $pid 2>/dev/null; do
		sleep 0.2
		if [ $((SECONDS - start)) -gt "$LIMIT" ]; then
			# What it was doing: the lines of our own code in every thread.
			sample $pid 1 -mayDie 2>/dev/null | sed '/^Total number in stack/,$d' | grep -E "Thread_|chimeraEDITPackageTests\)" | sed -E 's/^[ +!:|]*//; s/\(in chimeraEDITPackageTests\) *//' |
				awk '/Thread_/ { t = $0; next } { if (t != "") { print "  " t; t = "" } print "      " $0 }' | cut -c1-220 > "$2.sample"
			kill $pid 2>/dev/null; wait $pid 2>/dev/null
			{ echo "✘ stopped after $LIMIT seconds"; cat "$2.sample"; } >> "$2"
		fi
	done
	wait $pid; local r=$?
	echo "$r $((SECONDS - start))" > "$2.part"; mv "$2.part" "$2.end"
}

FAILED=0
report() {  # index
	local p="${PARTS[$1]}" log="$LOGS/$1" r t
	read -r r t < "$log.end"
	if [ "$r" -eq 0 ] && grep -qE "Test run with [1-9]" "$log"; then
		printf 'ok      %-20s %3s s  %s\n' "$p" "$t" "$(grep "Test run with" "$log" | tail -1 | grep -oE "[0-9]+ tests? passed")"
	elif grep -q "Test run with 0 tests" "$log" || [ "$r" -eq 69 ]; then
		FAILED=1; echo "EMPTY   $p: no test has this name"
	else
		FAILED=1
		printf 'FAILED  %-20s %3s s\n' "$p" "$t"
		grep -aE -A3 "✘|error:|recorded an issue|^↳" "$log" | grep -avE "Testing Library Version|^--$|^✔|^◇" | cut -c1-400 | head -60
		grep -qE "Test run with" "$log" || tail -60 "$log"      # it crashed or was stopped
	fi
	[ $SLOW -eq 1 ] && grep -oE "Test [^ ]+ (passed|failed) after [0-9.]+ seconds" "$log" | awk '$5 > 1 { printf "          %6.1f s  %s\n", $5, $2 }' | sort -rn
	return 0
}

declare -a STATE
next=0 busy=0 left=${#PARTS[@]}
while [ "$left" -gt 0 ]; do
	while [ "$busy" -lt "$AT_ONCE" ] && [ "$next" -lt ${#PARTS[@]} ]; do
		run "${PARTS[$next]}" "$LOGS/$next" & STATE[$next]=1; next=$((next + 1)); busy=$((busy + 1))
	done
	sleep 0.2
	for i in "${!STATE[@]}"; do
		if [ "${STATE[$i]}" = 1 ] && [ -f "$LOGS/$i.end" ]; then STATE[$i]=2; busy=$((busy - 1)); left=$((left - 1)); report "$i"; fi
	done
done
echo "$SECONDS s in all"
exit $FAILED
