#!/bin/zsh
# End-to-end update test on this Mac, with no clicks: the installed app updates itself through Sparkle from a
# DMG made by the real release script, served from a local feed. Nothing goes online.
#
#   scripts/test-update.sh            old = the version in project.yml, new = old + ".99"
#   OLD=1.3 NEW=1.4 scripts/test-update.sh
#   scripts/test-update.sh --keep     leave the updated test build running (default: put the old one back)
#
# Steps: install OLD -> build NEW (one build number higher) as a DMG -> feed on localhost:8765 -> restart the app
# in test mode (it checks at launch and presses Install / Restart Now itself) -> wait until NEW is running ->
# clean up. Needs the Sparkle key in the Keychain (account "kefcontrol"). Prints PASS or FAIL.
set -euo pipefail
cd "${0:A:h}/.."
[[ -f local.env ]] && source local.env
DOMAIN=com.mrtnplm.kefcontrol
APP=/Applications/KEFControl.app
LOG="$HOME/Library/Application Support/KEFControl/log.txt"
PORT=8765
OLD="${OLD:-$(sed -nE 's/^ *MARKETING_VERSION: "?([^"]+)"?/\1/p' project.yml | head -1)}"
NEW="${NEW:-$OLD.99}"
KEEP=; [[ "${1:-}" == "--keep" ]] && KEEP=1
TMP=$(mktemp -d)
SERVER=

say() { print -P "%B==> $*%b"; }
cleanup() {
  [[ -n "$SERVER" ]] && kill "$SERVER" 2>/dev/null || true
  defaults delete $DOMAIN updateFeedURL 2>/dev/null || true
  defaults delete $DOMAIN updateTestAutoInstall 2>/dev/null || true
  rm -rf "$TMP"
}
trap cleanup EXIT
running() { pgrep -x KEFControl | head -1; }
installed() { defaults read "$APP/Contents/Info" CFBundleShortVersionString 2>/dev/null; }

lsof -ti tcp:$PORT -sTCP:LISTEN >/dev/null && { echo "Port $PORT is in use: stop that server first."; exit 1; }

# 1. The old version, as users have it.
BASE=$(date +%Y%m%d%H%M)
say "installing $OLD (build $BASE)"
VERSION=$OLD BUILD_NUMBER=$BASE ./build.sh --install | tail -1

# 2. The new version, through the release script's DMG steps (signed, checked inside the DMG).
say "building $NEW (build $((BASE + 1))) as a DMG"
VERSION=$NEW BUILD_NUMBER=$((BASE + 1)) RELEASE_TEST=1 scripts/release.sh 2>&1 | grep -E "built|signature ok|error" || true
DMG=dist/KEFControl-$NEW.dmg
[[ -f "$DMG" ]] || { echo "FAIL: no $DMG"; exit 1; }
cp "$DMG" "$TMP/"
python3 scripts/appcast.py "$NEW" "$TMP/${DMG:t}" build/KEFControl.app --test-notes \
  --out "$TMP/appcast.xml" --url "http://localhost:$PORT/${DMG:t}"

# 3. Serve it and restart the app in test mode.
(cd "$TMP" && exec python3 -I -m http.server $PORT --bind 127.0.0.1 >/dev/null 2>&1) &
SERVER=$!
sleep 1
defaults write $DOMAIN updateFeedURL "http://localhost:$PORT/appcast.xml"
defaults write $DOMAIN updateTestAutoInstall -bool true
MARK=$(wc -l < "$LOG")
say "restarting $OLD in test mode"
pkill -x KEFControl 2>/dev/null || true; sleep 1   # also a copy Sparkle started outside launchd
launchctl kickstart -k gui/$(id -u)/$DOMAIN

# 4. Wait for the new version to be running (Sparkle relaunches it).
OK=
for _ in {1..90}; do
  sleep 2
  if [[ "$(installed)" == "$NEW" ]] && tail -n +$((MARK + 1)) "$LOG" | grep -q "update installed: relaunching" \
     && [[ -n "$(running)" ]]; then OK=1; break; fi
  tail -n +$((MARK + 1)) "$LOG" | grep -qE "update failed" && break
done
sleep 3
echo "--- log"
tail -n +$((MARK + 1)) "$LOG" | grep -E "update|started|stopping|relaunch" | sed 's/^/  /'
echo "---"

# 5. Put things back.
defaults delete $DOMAIN updateFeedURL 2>/dev/null || true
defaults delete $DOMAIN updateTestAutoInstall 2>/dev/null || true
rm -f "$DMG"
if [[ -z "$KEEP" ]]; then
  say "putting $OLD back"
  # Sparkle started the new copy itself, outside launchd: stop it so launchd's copy is the only one.
  pkill -x KEFControl || true
  sleep 1
  VERSION=$OLD ./build.sh --install | tail -1
  sleep 3
fi

if [[ -n "$OK" ]]; then
  print -P "%F{green}%BPASS%b%f: $OLD updated itself to $NEW from a DMG (now installed: $(installed), running pid $(running))"
else
  print -P "%F{red}%BFAIL%b%f: $NEW didn't get installed and relaunched (installed: $(installed))"
  exit 1
fi
