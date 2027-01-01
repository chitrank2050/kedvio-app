#!/bin/sh
# Installs or updates Kedvio for Mac:
#   curl -fsSL https://github.com/chitrank2050/kedvio-app/raw/main/scripts/install.sh | sh
set -eu

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

bundle_id() { /usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$1/Contents/Info.plist" 2> /dev/null || true; }

# Holds the file $1 for this script. macOS lets go of it when the script ends, however it ends.
take_lock() {
    exec 9> "$1"
    /usr/bin/perl -MFcntl=:flock -e 'open(my $file, ">&=", 9) or exit 1; flock($file, LOCK_EX | LOCK_NB) or exit 1'
}

# An install that was cut off, by a power cut for example, can leave the app in a hidden folder.
recover() {
    for folder in "$HOME/Applications" "$system"; do
        for left in "$folder"/.kedvio-install.*; do
            if [ ! -d "$left" ] || [ -L "$left" ] || [ ! -w "$left" ]; then continue; fi
            # Another app has taken its place, so the old Kedvio stays where it is.
            if [ -e "$folder/Kedvio.app" ] && [ "$(bundle_id "$folder/Kedvio.app")" != dev.kedvio.workspace ]; then continue; fi
            if [ ! -e "$folder/Kedvio.app" ] && [ -d "$left/previous.app" ]; then
                mv "$left/previous.app" "$folder/Kedvio.app" || continue
                printf 'The last update was cut off, so your Kedvio was put back first.\n'
            fi
            rm -rf "$left" || true
        done
    done
}

# Until the new app is in place, the old one goes back.
cleanup() {
    if [ -n "$stage" ] && [ -d "$stage/previous.app" ] && [ ! -e "$app" ] && ! mv "$stage/previous.app" "$app"; then
        printf 'Your Kedvio is safe, but could not be put back. It is in %s\n' "$stage" >&2
        stage=
    fi
    if [ -n "$mounted" ]; then hdiutil detach -quiet -force "$work/image" || true; fi
    if [ -n "$stage" ]; then rm -rf "$stage" || true; fi
    if [ -n "$work" ]; then rm -rf "$work" || true; fi
}

# Runs only once the whole script has arrived: `curl | sh` could otherwise run half of it.
main() {
    system=${KEDVIO_SYSTEM_APPS:-/Applications}
    from=${KEDVIO_DOWNLOAD_URL:-https://github.com/chitrank2050/kedvio-app/releases/latest/download}
    [ "$(uname -s)" = Darwin ] || fail 'Kedvio for Mac needs a Mac.'
    [ "$(sysctl -n hw.optional.arm64 2> /dev/null || true)" = 1 ] || fail 'Kedvio needs a Mac with Apple Silicon.'
    [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail 'Kedvio needs macOS 14 or newer.'
    [ "$(id -u)" != 0 ] || fail 'Run this without sudo. Kedvio installs into your own Applications folder.'

    mkdir -p "$HOME/Library/Caches"
    take_lock "$HOME/Library/Caches/dev.kedvio.install.lock" || fail 'Kedvio is already being installed. Wait for that to finish, then try again.'
    stage=
    mounted=
    work=
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM
    recover

    # An app already dragged to /Applications is updated there.
    app="$HOME/Applications/Kedvio.app"
    if [ "$(bundle_id "$system/Kedvio.app")" = dev.kedvio.workspace ]; then app="$system/Kedvio.app"; fi
    [ ! -L "$app" ] || fail "$app is a link. Remove it, then try again."
    if [ -e "$app" ] && [ "$(bundle_id "$app")" != dev.kedvio.workspace ]; then
        fail "$app is another app. Move it, then try again."
    fi
    mkdir -p "$(dirname "$app")"
    work=$(mktemp -d)
    # Next to the app, so putting it in place is one move.
    stage=$(mktemp -d "$(dirname "$app")/.kedvio-install.XXXXXX" 2> /dev/null) ||
        fail "You can't change $(dirname "$app"). Ask the person who manages this Mac to update Kedvio."

    printf 'Downloading Kedvio...\n'
    curl --fail --silent --show-error --location --output "$work/Kedvio.dmg" "$from/Kedvio.dmg"
    curl --fail --silent --show-error --location --output "$work/Kedvio.dmg.sha256" "$from/Kedvio.dmg.sha256"
    (cd "$work" && shasum -a 256 --check --status Kedvio.dmg.sha256) || fail 'The download is damaged. Try again.'

    mkdir "$work/image"
    mounted=1
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/image" "$work/Kedvio.dmg"
    ditto "$work/image/Kedvio.app" "$stage/Kedvio.app"
    [ "$(bundle_id "$stage/Kedvio.app")" = dev.kedvio.workspace ] || fail "The download isn't Kedvio."
    codesign --verify --strict --deep "$stage/Kedvio.app" || fail 'The download is damaged. Try again.'

    # Quits only the copy that is being replaced.
    running=$(ps -ax -o pid=,comm=)
    for pid in $(printf '%s\n' "$running" | awk -v path="$app/Contents/MacOS/Kedvio" '{pid = $1; sub(/^ *[0-9]+ +/, ""); if ($0 == path) print pid}'); do
        kill -TERM "$pid" 2> /dev/null || continue
        tries=0
        while kill -0 "$pid" 2> /dev/null; do
            tries=$((tries + 1))
            [ "$tries" -lt 50 ] || fail 'Kedvio is still open. Quit it, then try again.'
            sleep 0.1
        done
    done
    if [ -e "$app" ]; then
        # Looked at again, because the download took a while.
        [ "$(bundle_id "$app")" = dev.kedvio.workspace ] || fail "$app is another app now. Move it, then try again."
        mv "$app" "$stage/previous.app"
    fi
    # Someone else on this Mac may have just installed it here.
    [ ! -e "$app" ] || fail "$app was changed by someone else just now. Try again."
    mv "$stage/Kedvio.app" "$app"
    printf 'Installed Kedvio %s in %s\n' "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")" "$(dirname "$app")"
    [ -n "${KEDVIO_NO_OPEN:-}" ] || open "$app" 9>&- || printf 'Open it from there.\n'
}

main
