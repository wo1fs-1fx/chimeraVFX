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
	osascript -e 'tell application id "engineering.chimera.vfx" to quit' >/dev/null 2>&1 || pkill -x chimeraVFX || true
	for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -xq chimeraVFX || break; sleep 0.5; done
fi

rm -rf /Applications/chimeraVFX.app
ditto dist/chimeraVFX.app /Applications/chimeraVFX.app
codesign --verify --strict /Applications/chimeraVFX.app

mkdir -p "$HOME/.local/bin"
ln -sf /Applications/chimeraVFX.app/Contents/Helpers/chimeravfx "$HOME/.local/bin/chimeravfx"

[ "${1:-}" = "--quiet" ] || open /Applications/chimeraVFX.app
echo "installed /Applications/chimeraVFX.app and ~/.local/bin/chimeravfx"
