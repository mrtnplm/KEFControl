#!/bin/zsh
# Build KEFControl.app (universal: Apple silicon + Intel) into build/.
#
#   ./build.sh                 build build/KEFControl.app
#   ./build.sh --install       also copy it to $INSTALL_DIR (default /Applications) and restart it
#
# Signing: set SIGN_IDENTITY (e.g. "Developer ID Application: Name (TEAMID)"); without it the app
# is signed ad hoc, which is fine for running it on your own Mac. Optional local.env (git-ignored)
# can set SIGN_IDENTITY and INSTALL_DIR.
set -euo pipefail
cd "${0:A:h}"
[[ -f local.env ]] && source local.env
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
VERSION="${VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-1.0}"
APP=build/KEFControl.app

mkdir -p build
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos15.0 Sources/*.swift -o build/KEFControl-$arch
done
lipo -create build/KEFControl-arm64 build/KEFControl-x86_64 -output build/KEFControl

if [[ ! -f build/AppIcon.icns ]]; then
  swiftc -O tools/make-icon.swift -o build/make-icon
  rm -rf build/AppIcon.iconset && build/make-icon build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/KEFControl "$APP/Contents/MacOS/KEFControl"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.martin.kefcontrol</string>
  <key>CFBundleName</key><string>KEFControl</string>
  <key>CFBundleDisplayName</key><string>KEFControl</string>
  <key>CFBundleExecutable</key><string>KEFControl</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
  <key>NSBonjourServices</key><array><string>_kef-info._tcp</string></array>
  <key>NSLocalNetworkUsageDescription</key><string>KEFControl talks to your KEF speaker on the local network to power it on and off.</string>
</dict></plist>
PLIST
codesign -f -s "$SIGN_IDENTITY" --options runtime --timestamp=none "$APP" 2>&1 | grep -v "replacing existing" || true
[[ "$SIGN_IDENTITY" != "-" ]] && codesign -f -s "$SIGN_IDENTITY" --options runtime --timestamp "$APP" 2>&1 | grep -v "replacing existing" || true
echo "built $APP ($VERSION)"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$INSTALL_DIR"
  rm -rf "$INSTALL_DIR/KEFControl.app" && cp -R "$APP" "$INSTALL_DIR/"
  # Restart: a LaunchAgent if you made one, otherwise quit and reopen the app.
  if ! launchctl kickstart -k "gui/$(id -u)/com.martin.kefcontrol" 2>/dev/null; then
    pkill -x KEFControl 2>/dev/null || true; sleep 1; open "$INSTALL_DIR/KEFControl.app"
  fi
  echo "installed $INSTALL_DIR/KEFControl.app"
fi
