#!/bin/sh
# ビルドして /Applications のアプリを差し替える
set -e
cd "$(dirname "$0")/.."
./scripts/build.sh
TARGET=/Applications/diskmng.app
if pgrep -f "^$TARGET/Contents/MacOS/diskmng" >/dev/null; then
  echo "diskmng が起動中です。終了してからもう一度実行してください" >&2
  exit 1
fi
rm -rf "$TARGET"
ditto dist/diskmng.app "$TARGET"
echo "$TARGET"
