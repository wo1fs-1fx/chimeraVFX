#!/usr/bin/env bash
#
# install.sh — puts dist/chimeraEDIT.app in /Applications (replacing an older copy, after quitting it) and links the chimeraedit
# command into ~/.local/bin. Builds first if needed.
#
#   scripts/build-app.sh && scripts/install.sh
#
# The app was called chimeraVFX until version 0.2. A copy under that name is replaced, too: projects and settings come along when the app
# is opened, and the chimeravfx command goes on working where it was in use.
set -euo pipefail
cd "$(dirname "$0")/.."

[ -d dist/chimeraEDIT.app ] || scripts/build-app.sh

# The process of the app itself, if it is open. (Not by its name: servers that agents have started are the same program. They can go on working.)
running() {    # identifier
	local app
	app="$(lsappinfo find bundleid="$1" 2>/dev/null | head -1)"
	[ -z "$app" ] || lsappinfo info -only pid "$app" 2>/dev/null | tr -dc 0-9
}
quit() {    # name, identifier
	local pid said
	pid="$(running "$2" || true)"
	[ -n "$pid" ] || return 0
	# During an export it asks before it quits (-128: it is still there and has a question). The export is not to be lost.
	said="$(osascript -e "tell application id \"$2\" to quit" 2>&1)" || case "$said" in *-128*) ;; *) kill "$pid" || true ;; esac
	for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || return 0; sleep 0.5; done
	echo "$1 is still open, with an export or a question. Quit it, then run this again: nothing has changed." >&2
	exit 1
}
quit chimeraEDIT engineering.chimera.edit
quit chimeraVFX engineering.chimera.vfx

# Copied next to the older one first: when that fails, with a full disk, the older one is still there. (Compressed by the file system it takes half
# the room, and starts as fast.)
NEW=/Applications/.chimeraEDIT.new
rm -rf "$NEW"
ditto --hfsCompression dist/chimeraEDIT.app "$NEW" && codesign --verify --strict "$NEW" || { rm -rf "$NEW"; echo "The app couldn't be copied to /Applications. Nothing has changed." >&2; exit 1; }
rm -rf /Applications/chimeraEDIT.app
mv "$NEW" /Applications/chimeraEDIT.app
OLD=/Applications/chimeraVFX.app
TOOL=/Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit
if [ "$(defaults read "$OLD/Contents/Info" CFBundleIdentifier 2>/dev/null)" = engineering.chimera.vfx ]; then
	rm -rf "$OLD"
	echo "removed $OLD, which this replaces. Start agents that are open now again: what they draw needs files that were in there. An agent that was set up with a path in there needs the new one. Claude Code: claude mcp remove chimeravfx; claude mcp add chimeraedit -- $TOOL mcp"
fi
mkdir -p "$HOME/.local/bin"
ln -sf "$TOOL" "$HOME/.local/bin/chimeraedit"
[ -L "$HOME/.local/bin/chimeravfx" ] && ln -sf "$TOOL" "$HOME/.local/bin/chimeravfx"

[ "${1:-}" = "--quiet" ] || open /Applications/chimeraEDIT.app
echo "installed /Applications/chimeraEDIT.app and ~/.local/bin/chimeraedit"
# Chimera runs a copy of its own of the Head, and one from before looks for chimeraVFX.
case "$("$TOOL" chimera 2>/dev/null || true)" in *"older version"*) echo "The Head in Chimera is an older version. To bring it up to date: chimeraedit chimera add" ;; esac
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "To run chimeraedit by its name, add this line to ~/.zshrc and open a new Terminal window: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;; esac
