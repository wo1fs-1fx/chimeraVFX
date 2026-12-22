#!/usr/bin/env bash
#
# install.sh — puts dist/chimeraVFX.app in /Applications (replacing an older copy, after quitting it) and links the chimeravfx
# command into ~/.local/bin. Builds first if needed.
#
#   scripts/build-app.sh && scripts/install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

[ -d dist/chimeraVFX.app ] || scripts/build-app.sh

if pgrep -xq chimeraVFX; then
	# During an export it asks before it quits (-128: it is still there and has a question). The export is not to be lost.
	said="$(osascript -e 'tell application id "engineering.chimera.vfx" to quit' 2>&1)" || case "$said" in *-128*) ;; *) pkill -x chimeraVFX || true ;; esac
	for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -xq chimeraVFX || break; sleep 0.5; done
	if pgrep -xq chimeraVFX; then echo "chimeraVFX is still open, with an export or a question. Quit it, then run this again: nothing has changed." >&2; exit 1; fi
fi

# Copied next to the older one first: when that fails, with a full disk, the older one is still there.
NEW=/Applications/.chimeraVFX.new
rm -rf "$NEW"
ditto dist/chimeraVFX.app "$NEW" && codesign --verify --strict "$NEW" || { rm -rf "$NEW"; echo "The app couldn't be copied to /Applications. Nothing has changed." >&2; exit 1; }
rm -rf /Applications/chimeraVFX.app
mv "$NEW" /Applications/chimeraVFX.app

mkdir -p "$HOME/.local/bin"
ln -sf /Applications/chimeraVFX.app/Contents/Helpers/chimeravfx "$HOME/.local/bin/chimeravfx"

[ "${1:-}" = "--quiet" ] || open /Applications/chimeraVFX.app
echo "installed /Applications/chimeraVFX.app and ~/.local/bin/chimeravfx"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "To run chimeravfx by its name, add this line to ~/.zshrc and open a new Terminal window: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;; esac
