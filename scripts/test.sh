#!/bin/sh
# Runs the install script's checks and the app's unit tests. With only the Command Line Tools installed (no Xcode), SwiftPM's
# default build system doesn't find the Swift Testing macro plugin, so point it there.
set -eu
cd "$(dirname "$0")/.."
all=no
if [ $# -eq 0 ]; then
  all=yes
  sh Tests/check-install.sh
fi
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$plugins" ]; then set -- -Xswiftc -plugin-path -Xswiftc "$plugins" "$@"; fi
swift test "$@"
# Again with a single shared thread: time limits must hold when a busy Mac has none to spare.
if [ "$all" = yes ]; then LIBDISPATCH_COOPERATIVE_POOL_STRICT=1 swift test "$@" --skip-build; fi
