#!/bin/sh
# Makes the files of a release in .build/release and publishes nothing:
#   Kedvio.dmg          what people download, by hand, with install.sh or with the Update button
#   Kedvio.dmg.sha256   its checksum
#   appcast.xml         tells installed apps about this version, signed with the update key
#   notes.md            this version's part of CHANGELOG.md
set -eu
cd "$(dirname "$0")/.."

# The public half of the update key. Installed apps accept only updates signed with the other half,
# so changing it cuts off everyone who has the app.
update_key=${KEDVIO_UPDATE_KEY:-3atFf4N2CuAfDqJJzIYS3sf+e3uaNLORLuLEHEHap8c=}
# Kept from the programs the build runs; only the signing step gets it.
signing_key=${KEDVIO_SIGNING_KEY:-}
unset KEDVIO_SIGNING_KEY
releases=${KEDVIO_RELEASES_URL:-https://github.com/chitrank2050/kedvio-app/releases}

version=${1:-}
if ! printf '%s\n' "$version" | grep -Eqx '[0-9]+\.[0-9]+\.[0-9]+'; then
    printf 'Usage: sh scripts/release.sh <version>, for example 0.1.0\n' >&2
    exit 2
fi
if [ -z "$update_key" ]; then
    printf 'There is no update key yet. See docs/RELEASING.md.\n' >&2
    exit 1
fi
changes=$(git status --porcelain)
if [ -n "$changes" ]; then
    printf 'Commit or put away your changes first, so the release matches a commit.\n' >&2
    exit 1
fi

# Two builds at once would mix their files.
. scripts/lock.sh
mkdir -p "$PWD/.build"
if ! take_lock "$PWD/.build/release.lock"; then
    printf 'A release is already being built here. Wait for that to finish, then try again.\n' >&2
    exit 1
fi
work=
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
out="$PWD/.build/release"
rm -rf "$out"
mkdir -p "$out"
work=$(mktemp -d)

awk -v heading="## $version" '$0 == heading {on = 1; next} /^## / {on = 0} on' CHANGELOG.md > "$out/notes.md"
if ! grep -q '[^[:space:]]' "$out/notes.md"; then
    printf 'CHANGELOG.md has nothing under "## %s".\n' "$version" >&2
    exit 1
fi

cli=$(sh scripts/fetch-cli.sh "$work/cli")
KEDVIO_CLI="$cli" KEDVIO_APP_VERSION="$version" KEDVIO_UPDATE_KEY="$update_key" \
    KEDVIO_FEED_URL="$releases/latest/download/appcast.xml" sh scripts/build-local.sh "$work/image" >&2

# Only the app and a shortcut to drag it to; the compiler's cache stays out.
rm -rf "$work/image/module-cache"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -volname Kedvio -srcfolder "$work/image" -format UDZO "$out/Kedvio.dmg"

mkdir "$work/feed"
cp "$out/Kedvio.dmg" "$work/feed/"
cp "$out/notes.md" "$work/feed/Kedvio.md"
appcast="$PWD/.build/artifacts/sparkle/Sparkle/bin/generate_appcast"
set -- --embed-release-notes --maximum-deltas 0 --link "$releases" --download-url-prefix "$releases/download/v$version/" "$work/feed"
# The private half comes from the secret on GitHub, and from the Keychain on a Mac.
if [ -n "$signing_key" ]; then
    printf '%s' "$signing_key" | "$appcast" --ed-key-file - "$@" >&2
else
    "$appcast" --account kedvio "$@" >&2
fi
cp "$work/feed/appcast.xml" "$out/"
# The feed must name this app, or installed copies ignore it.
grep -qF '<sparkle:bundleIdentifier>dev.kedvio.workspace</sparkle:bundleIdentifier>' "$out/appcast.xml"
# The feed must point at this version's file on the release page.
grep -qF "url=\"$releases/download/v$version/Kedvio.dmg\" length=\"$(stat -f %z "$out/Kedvio.dmg")\"" "$out/appcast.xml"
swift scripts/check-update.swift "$out/appcast.xml" "$out/Kedvio.dmg" "$update_key" >&2
(cd "$out" && shasum -a 256 Kedvio.dmg > Kedvio.dmg.sha256)
printf '%s\n' "$out"
