#!/bin/sh
# Prepares a fresh clone: installs the missing tools with Homebrew and turns on the Git hooks.
set -eu
cd "$(dirname "$0")/.."
if ! command -v brew > /dev/null; then
    printf 'Install Homebrew first: https://brew.sh\n' >&2
    exit 1
fi
if ! xcrun --find swift-format > /dev/null 2>&1; then
    printf 'swift-format is missing. Install Xcode 16 or newer, or its Command Line Tools: xcode-select --install\n' >&2
    exit 1
fi
# Anything already on the PATH stays as it is, so a Node from elsewhere isn't doubled.
missing=
for tool in actionlint gitleaks lefthook shellcheck swiftlint zizmor; do
    command -v "$tool" > /dev/null || missing="$missing $tool"
done
command -v npx > /dev/null || missing="$missing node"
# shellcheck disable=SC2086
if [ -n "$missing" ]; then brew install $missing; fi
lefthook install
printf 'Ready. Build and open the app with: sh scripts/install-local.sh\n'
