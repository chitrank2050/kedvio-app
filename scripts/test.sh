#!/bin/sh
# Runs the install script's checks and the app's unit tests. With only the Command Line Tools installed (no Xcode), SwiftPM's
# default build system doesn't find the Swift Testing macro plugin, so point it there.
set -eu
cd "$(dirname "$0")/.."
if [ $# -eq 0 ]; then sh Tests/check-install.sh; fi
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$plugins" ]; then
  exec swift test -Xswiftc -plugin-path -Xswiftc "$plugins" "$@"
fi
exec swift test "$@"
