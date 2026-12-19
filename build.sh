#!/bin/zsh
# Build KEFControl.app (universal: Apple silicon + Intel) with its widget extension into build/.
#
#   ./build.sh                 build build/KEFControl.app
#   ./build.sh --install       also copy it to $INSTALL_DIR (default /Applications) and restart it
#
# Needs Xcode and XcodeGen (brew install xcodegen). Signing: set DEVELOPMENT_TEAM and SIGN_IDENTITY
# (e.g. "Developer ID Application: Name (TEAMID)") in a git-ignored local.env; without them the app is
# signed ad hoc, which runs on your own Mac (widgets then can't share the app group).
set -euo pipefail
cd "${0:A:h}"
[[ -f local.env ]] && source local.env
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}"
INSTALL_DIR="${INSTALL_DIR:-/Applications}"
VERSION="${VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}"
VERSION="${VERSION:-1.0}"
APP=build/KEFControl.app

mkdir -p build/gen
# App icon: a layered Icon Composer bundle (Liquid Glass on 26; actool adds a flat .icns for 15).
if [[ ! -f Resources/AppIcon.icon/icon.json ]]; then
  swiftc -O tools/make-liquid-icon.swift -o build/make-liquid-icon
  build/make-liquid-icon "$PWD/Resources/AppIcon.icon"
fi

xcodegen generate --quiet > /dev/null
# App group shared by the app and the widget: team-prefixed when signing with a team.
GROUP="${DEVELOPMENT_TEAM:+$DEVELOPMENT_TEAM.}com.mrtnplm.kefcontrol"
SIGNING=(CODE_SIGNING_ALLOWED=NO)   # signed below, inside out, with the right entitlements
xcodebuild -project KEFControl.xcodeproj -scheme KEFControl -configuration Release \
  -derivedDataPath build/dd -destination 'generic/platform=macOS' -quiet \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}" \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" KEF_APP_GROUP="$GROUP" "${SIGNING[@]}" build > build/xcodebuild.log 2>&1 \
  || { grep -vE "DVTPlugIn|CoreDevice|Simulator|^Details: |^Failure Reason: |^Recovery Suggestion: " build/xcodebuild.log | tail -40
       echo "xcodebuild failed (full log: build/xcodebuild.log)"; exit 1; }
grep -E "\.swift:[0-9]+:[0-9]+: (warning|error): " build/xcodebuild.log | sort -u || true
rm -rf "$APP" && cp -R build/dd/Build/Products/Release/KEFControl.app "$APP"

# Entitlements with the same group id.
ent() { # $1 = file, $2 = sandbox true/false
  cat > "$1" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
$([[ "$2" == true ]] && echo '  <key>com.apple.security.app-sandbox</key><true/>')
  <key>com.apple.security.application-groups</key><array><string>$GROUP</string></array>
</dict></plist>
PLIST
}
ent build/gen/app.entitlements false
ent build/gen/widgets.entitlements true
TS=(--timestamp=none); [[ "$SIGN_IDENTITY" != "-" ]] && TS=(--timestamp)
sign() { # $1 = entitlements, $2 = bundle; shows codesign's own error and stops on failure
  local out
  if ! out=$(codesign -f -s "$SIGN_IDENTITY" --options runtime "${TS[@]}" --entitlements "$1" "$2" 2>&1); then
    echo "$out" >&2; echo "codesign failed: $2" >&2; exit 1
  fi
  echo "$out" | grep -v "replacing existing" || true
}
# Sparkle (updates): its XPC services are only for sandboxed apps, so they're left out. Its helpers are
# signed with our identity, inside out, as https://sparkle-project.org/documentation/sandboxing/ describes.
SPK="$APP/Contents/Frameworks/Sparkle.framework"
if [[ -d "$SPK" ]]; then
  rm -rf "$SPK/Versions/B/XPCServices" "$SPK/XPCServices"
  for p in "$SPK/Versions/B/Autoupdate" "$SPK/Versions/B/Updater.app" "$SPK"; do
    out=$(codesign -f -s "$SIGN_IDENTITY" --options runtime "${TS[@]}" "$p" 2>&1) || { echo "$out" >&2; echo "codesign failed: $p" >&2; exit 1; }
  done
fi
sign build/gen/widgets.entitlements "$APP/Contents/PlugIns/KEFControlWidgets.appex"
sign build/gen/app.entitlements "$APP"
codesign --verify --deep --strict "$APP"
echo "built $APP ($VERSION)"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$INSTALL_DIR"
  rm -rf "$INSTALL_DIR/KEFControl.app" && cp -R "$APP" "$INSTALL_DIR/"
  # Restart. Quit every running copy first: after an in-app update, Sparkle starts the new version itself,
  # outside a LaunchAgent, and that copy would make the fresh one quit ("already running").
  pkill -x KEFControl 2>/dev/null || true; sleep 1
  if ! launchctl kickstart -k "gui/$(id -u)/com.mrtnplm.kefcontrol" 2>/dev/null; then
    open "$INSTALL_DIR/KEFControl.app"
  fi
  echo "installed $INSTALL_DIR/KEFControl.app"
fi
