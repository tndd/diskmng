#!/bin/sh
# Xcode なしでは Swift Testing の場所を指定する必要がある
set -e
cd "$(dirname "$0")/.."
D=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
if [ "$(xcode-select -p)" = /Library/Developer/CommandLineTools ]; then
  exec swift test -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xswiftc -F -Xswiftc "$D" -Xlinker -F -Xlinker "$D" -Xlinker -rpath -Xlinker "$D" "$@"
fi
exec swift test "$@"
