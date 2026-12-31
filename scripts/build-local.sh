#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

build_dir=${1:-"$PWD/.build"}
final="$build_dir/Kedvio.app"
mkdir -p "$build_dir"
if [ -e "$final" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$final/Contents/Info.plist" 2>/dev/null)" != dev.kedvio.workspace ]; then
    printf '%s is another app; build into a different folder.\n' "$final" >&2
    exit 1
fi
# Built apart and moved at the end, so a build that fails leaves no broken app behind.
work=$(mktemp -d "$build_dir/.kedvio-build.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
bundle="$work/Kedvio.app"
cache="$build_dir/module-cache"
plist="$bundle/Contents/Info.plist"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Frameworks" "$cache"
# Sparkle installs updates. Package.resolved pins its version and SwiftPM checks the download.
swift package resolve >&2
sparkle="$PWD/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64"
ditto "$sparkle/Sparkle.framework" "$bundle/Contents/Frameworks/Sparkle.framework"
mkdir -p "$bundle/Contents/Resources"
cp "$PWD/.build/artifacts/sparkle/Sparkle/LICENSE" "$bundle/Contents/Resources/Sparkle-LICENSE.txt"
# Every source file, whatever folder it is in; none has a space in its path.
# shellcheck disable=SC2046
swiftc -swift-version 6 -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path "$cache" -parse-as-library -O \
    -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    $(find Sources/KedvioWorkspace -name '*.swift' | sort) -o "$bundle/Contents/MacOS/Kedvio"

plutil -create xml1 "$plist"
plutil -insert CFBundleIdentifier -string dev.kedvio.workspace "$plist"
plutil -insert CFBundleExecutable -string Kedvio "$plist"
plutil -insert CFBundleName -string "Kedvio" "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
# Sparkle compares CFBundleVersion, so both carry the same number.
app_version=${KEDVIO_APP_VERSION:-0.1.0}
plutil -insert CFBundleShortVersionString -string "$app_version" "$plist"
plutil -insert CFBundleVersion -string "$app_version" "$plist"
# Only a release gets a feed. A build made here must never replace itself with a download.
if [ -n "${KEDVIO_FEED_URL:-}" ]; then
    plutil -insert SUFeedURL -string "$KEDVIO_FEED_URL" "$plist"
    plutil -insert SUPublicEDKey -string "${KEDVIO_UPDATE_KEY:?KEDVIO_FEED_URL needs KEDVIO_UPDATE_KEY, the public signing key}" "$plist"
    # The feed must be signed too, name this app, and nothing is unpacked before its signature is checked.
    plutil -insert SURequireSignedFeed -bool true "$plist"
    plutil -insert SUVerifyUpdateBeforeExtraction -bool true "$plist"
    plutil -insert SURequireFeedBundleIdentifier -bool true "$plist"
    # AppUpdater does the daily check; installing always waits for the person.
    plutil -insert SUEnableAutomaticChecks -bool false "$plist"
    plutil -insert SUAllowsAutomaticUpdates -bool false "$plist"
fi
plutil -insert LSMinimumSystemVersion -string 14.0 "$plist"
# The icon and menu bar glyph come from the Kedvio brand set (kedvio: scripts/brand/brand.swift).
cp Resources/AppIcon.icns Resources/MenuBarIcon.svg "$bundle/Contents/Resources/"
plutil -insert CFBundleIconFile -string AppIcon "$plist"
# The commit the app was built from, so Settings › About can say which build is installed.
commit=$(git rev-parse --short HEAD 2>/dev/null || true)
if [ -n "$commit" ] && ! git diff --quiet HEAD 2>/dev/null; then commit="$commit+"; fi
plutil -insert KedvioCommit -string "${commit:-unknown}" "$plist"
# The Kedvio CLI ships inside the app, so first run can install it on the person's say-so.
# KEDVIO_CLI picks the binary; otherwise the one on PATH.
cli=${KEDVIO_CLI:-}
if [ -z "$cli" ]; then cli=$(command -v kedvio 2>/dev/null || true); fi
if [ -n "$cli" ] && [ -x "$cli" ]; then
    cp "$cli" "$bundle/Contents/Resources/kedvio"
    chmod 755 "$bundle/Contents/Resources/kedvio"
    answer=$("$bundle/Contents/Resources/kedvio" --version)
    version=${answer#kedvio }
    # The app offers this copy as an update, so it must be Kedvio's CLI and nothing else.
    if ! printf '%s\n' "$answer" | grep -Eqx 'kedvio [0-9]+\.[0-9]+\.[0-9]+'; then
        printf '%s is not the Kedvio CLI: %s\n' "$cli" "$answer" >&2
        exit 1
    fi
    plutil -insert KedvioBundledCLI -string "$version" "$plist"
    codesign --force --sign - "$bundle/Contents/Resources/kedvio"
    printf 'Bundled Kedvio CLI %s from %s\n' "$version" "$cli" >&2
elif [ -n "${KEDVIO_FEED_URL:-}" ]; then
    printf 'A release must include the Kedvio CLI; set KEDVIO_CLI.\n' >&2
    exit 1
else
    printf 'No Kedvio CLI found to bundle; first run will say how to install it.\n' >&2
fi
plutil -lint "$plist"
codesign --force --sign - "$bundle"
codesign --verify --strict --deep "$bundle"
if [ -e "$final" ]; then mv "$final" "$work/previous.app"; fi
if ! mv "$bundle" "$final"; then
    if [ -e "$work/previous.app" ]; then mv "$work/previous.app" "$final"; fi
    exit 1
fi
printf '%s\n' "$final"
