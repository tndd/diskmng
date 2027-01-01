#!/bin/sh
# dist/diskmng.app を作る(Xcode 不要)
set -e
cd "$(dirname "$0")/.."
swift build -c release
APP=dist/diskmng.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Diskmng" "$APP/Contents/MacOS/diskmng"
swift scripts/make-icon.swift dist/icon.iconset
iconutil -c icns dist/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf dist/icon.iconset
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>diskmng</string>
  <key>CFBundleIdentifier</key><string>io.github.tndd.diskmng</string>
  <key>CFBundleName</key><string>diskmng</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>ja</string>
  <key>LSMinimumSystemVersion</key><string>15.8</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
# 設定でオンにした時だけ使う、使用量の記録。1時間ごとに起動し、書いたらすぐ終わる
mkdir -p "$APP/Contents/Library/LaunchAgents"
cat > "$APP/Contents/Library/LaunchAgents/io.github.tndd.diskmng.recorder.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>io.github.tndd.diskmng.recorder</string>
  <key>BundleProgram</key><string>Contents/MacOS/diskmng</string>
  <key>ProgramArguments</key><array><string>diskmng</string><string>--record-usage</string></array>
  <key>StartInterval</key><integer>3600</integer>
  <key>ProcessType</key><string>Background</string>
  <key>AssociatedBundleIdentifiers</key><string>io.github.tndd.diskmng</string>
</dict>
</plist>
PLIST
# 固定の証明書で署名すると、ビルドし直しても macOS の許可が引き継がれる。なければアドホック署名
IDENTITY="${DISKMNG_SIGN_IDENTITY:-MenuDrawer Local Signing}"
if ! security find-identity -v -p codesigning | grep -qF "\"$IDENTITY\""; then
  IDENTITY=-
fi
codesign --force --sign "$IDENTITY" "$APP"
echo "$APP"
