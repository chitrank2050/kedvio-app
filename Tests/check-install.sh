#!/bin/sh
# Checks scripts/install.sh with a stand-in app, in a throwaway home folder.
set -eu
cd "$(dirname "$0")/.."
home=$(mktemp -d)
other=
trap 'if [ -n "$other" ]; then kill "$other"; fi; rm -rf "$home"' EXIT
apps="$home/Applications"
app="$apps/Kedvio.app"

fail() {
    printf 'FAILED: %s\n' "$1" >&2
    cat "$home/output" >&2
    exit 1
}
stand_in() {
    mkdir -p "$1/Contents/MacOS"
    cp /usr/bin/true "$1/Contents/MacOS/Kedvio"
    plutil -create xml1 "$1/Contents/Info.plist"
    plutil -insert CFBundleIdentifier -string "${3:-dev.kedvio.workspace}" "$1/Contents/Info.plist"
    plutil -insert CFBundleExecutable -string Kedvio "$1/Contents/Info.plist"
    plutil -insert CFBundleShortVersionString -string "$2" "$1/Contents/Info.plist"
    codesign --force --sign - "$1" 2> /dev/null
}
version() { plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist" 2> /dev/null || printf none; }
left() { find "$apps" -maxdepth 1 -name '.kedvio-install.*' | wc -l | tr -d ' '; }
install() { HOME=$home KEDVIO_SYSTEM_APPS="$home/System" KEDVIO_NO_OPEN=1 KEDVIO_DOWNLOAD_URL="file://$1" sh scripts/install.sh > "$home/output" 2>&1; }

mkdir "$home/release"
stand_in "$home/image/Kedvio.app" 2.0.0
hdiutil create -quiet -volname Kedvio -srcfolder "$home/image" -format UDZO "$home/release/Kedvio.dmg"
(cd "$home/release" && shasum -a 256 Kedvio.dmg > Kedvio.dmg.sha256)

install "$home/release" || fail 'a first install'
[ "$(version) $(left)" = '2.0.0 0' ] || fail 'a first install leaves only the app'

# Cut off after the old app was moved away. This time the download fails too.
rm -rf "$app"
stand_in "$apps/.kedvio-install.cut/previous.app" 1.0.0
if install "$home/nothing"; then fail 'a missing download'; fi
[ "$(version) $(left)" = '1.0.0 0' ] || fail 'the app from before is put back'

# Cut off after the new app was in place.
mkdir "$apps/.kedvio-install.cut"
mv "$app" "$apps/.kedvio-install.cut/previous.app"
stand_in "$app" 1.5.0
install "$home/release" || fail 'an update after a cut-off one'
[ "$(version) $(left)" = '2.0.0 0' ] || fail 'the update replaces both'

# Cut off, then another app was put in its place.
mkdir "$apps/.kedvio-install.cut"
mv "$app" "$apps/.kedvio-install.cut/previous.app"
stand_in "$app" 9.0.0 com.example.other
if install "$home/release"; then fail 'another app in its place'; fi
[ "$(version) $(left)" = '9.0.0 1' ] || fail 'the other app and the old Kedvio both stay'
rm -rf "$app"

# The copy in the Applications folder everyone shares.
mkdir "$home/System"
stand_in "$home/System/.kedvio-install.cut/previous.app" 1.0.0
install "$home/release" || fail 'an update of the shared copy'
[ "$(plutil -extract CFBundleShortVersionString raw "$home/System/Kedvio.app/Contents/Info.plist")" = 2.0.0 ] ||
    fail 'the shared copy is put back and updated'
rm -rf "$home/System"

# shellcheck disable=SC2016
/usr/bin/perl -MFcntl=:flock -e 'open(my $file, ">", shift); flock($file, LOCK_EX); sleep 60' \
    "$home/Library/Caches/dev.kedvio.install.lock" &
other=$!
sleep 1
mkdir "$apps/.kedvio-install.busy"
if install "$home/release"; then fail 'two installs at once'; fi
[ "$(left)" = 1 ] || fail "another install's files are left alone"
kill -9 "$other"
wait "$other" 2> /dev/null || true
other=
install "$home/release" || fail 'an install after one that was killed'
[ "$(version) $(left)" = '2.0.0 0' ] || fail 'the files of the killed one are cleared'
printf 'The install script passed.\n'
