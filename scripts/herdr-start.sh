#!/bin/bash
# Herdr plugin startup hook and action. The app runs from a copy in the plugin state directory,
# because Herdr removes old installation directories after an update.
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
src="$repo_root/build/TskViewer.app"
# Herdr TUI plugins pass a state dir; otherwise (login item, by hand) the app lives in ~/Applications.
dest="${HERDR_PLUGIN_STATE_DIR:-$HOME/Applications}/TskViewer.app"
mkdir -p -- "$(dirname -- "$dest")"

if [[ ! -d "$src" ]]; then
    pgrep -xq TskViewer && exit 0
    printf 'Missing %s, run scripts/build-app.sh first\n' "$src" >&2
    exit 1
fi
if pgrep -xq TskViewer; then
    # Running the current build: nothing to do. Running an older one: quit it so the new build starts,
    # otherwise a rebuilt app never reaches the user.
    if cmp -s "$src/Contents/MacOS/TskViewer" "$dest/Contents/MacOS/TskViewer"; then
        exit 0
    fi
    osascript -e 'quit app id "dev.tsk-viewer.TskViewer"' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -xq TskViewer || break; sleep 0.5; done
    pkill -x TskViewer || true
fi
if ! cmp -s "$src/Contents/MacOS/TskViewer" "$dest/Contents/MacOS/TskViewer"; then
    rm -rf -- "$dest"
    ditto "$src" "$dest"
fi

# A menu bar app does not inherit PATH, so hand it the tool paths.
env_args=()
if [[ -n "${HERDR_BIN_PATH:-}" ]]; then
    env_args+=(--env "HERDR_PATH=$HERDR_BIN_PATH")
fi
if tsk_path="$(command -v tsk)"; then
    env_args+=(--env "TSK_PATH=$tsk_path")
fi
open ${env_args[@]+"${env_args[@]}"} "$dest"
