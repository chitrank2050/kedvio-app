#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
destination="$HOME/Applications/Kedvio.app"
workspace="$PWD/.build/Kedvio.app"
mkdir -p "$HOME/Applications" "$HOME/Library/Caches"
. scripts/lock.sh
# The same lock as install.sh.
if ! take_lock "$HOME/Library/Caches/dev.kedvio.install.lock"; then
    printf 'Kedvio is already being installed. Wait for that to finish, then try again.\n' >&2
    exit 1
fi
for bundle in "$workspace" "$destination"; do
    if [ -e "$bundle" ]; then
        test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$bundle/Contents/Info.plist")" = dev.kedvio.workspace
    fi
done
# An install that was cut off can leave the app in a hidden folder.
for left in "$HOME/Applications"/.kedvio-install.*; do
    if [ ! -d "$left" ] || [ -L "$left" ]; then continue; fi
    if [ ! -e "$destination" ] && [ -d "$left/previous.app" ]; then mv "$left/previous.app" "$destination"; fi
    rm -rf "$left"
done
stage=$(mktemp -d "$HOME/Applications/.kedvio-install.XXXXXX")
installed=
# Until the new app is in place and verified, the old one goes back.
cleanup() {
    if [ -z "$installed" ] && [ -d "$stage/previous.app" ]; then
        if [ -e "$destination" ]; then mv "$destination" "$stage/failed.app" || return; fi
        mv "$stage/previous.app" "$destination" || return
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# A failing test stops here, before the installed app is touched.
sh scripts/test.sh
# A build for this Mac never updates itself, whatever a release left in the environment.
unset KEDVIO_FEED_URL KEDVIO_UPDATE_KEY
sh scripts/build-local.sh "$stage"
# Quit only processes launched from these two bundles.
for bundle in "$workspace" "$destination"; do
    pids=$(ps -ax -o pid=,comm= | awk -v path="$bundle/Contents/MacOS/Kedvio" '{pid=$1; sub(/^ *[0-9]+ +/, ""); if ($0 == path) print pid}')
    for pid in $pids; do
        kill -TERM "$pid" || continue
        attempts=0
        while kill -0 "$pid" 2>/dev/null; do
            attempts=$((attempts + 1))
            [ "$attempts" -lt 50 ] || exit 1
            sleep 0.1
        done
    done
done
if [ -d "$destination" ]; then mv "$destination" "$stage/previous.app"; fi
mv "$stage/Kedvio.app" "$destination"
codesign --verify --strict --deep "$destination"
installed=1
if [ -d "$workspace" ]; then rm -rf "$workspace"; fi
open "$destination" 9>&-
