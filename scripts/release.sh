#!/bin/zsh
# Build a signed, universal KEFControl.app and package it as a drag-to-install DMG.
#
#   VERSION=1.0 scripts/release.sh              -> dist/KEFControl-1.0.dmg
#   VERSION=1.0 scripts/release.sh --notarize   also notarize + staple the DMG (needs a notarytool
#                                               keychain profile: NOTARY_PROFILE, default "kefcontrol")
#
# Then adds the release to appcast.xml (scripts/appcast.py), signed with the Sparkle key in the Keychain.
# Publish in this order: the GitHub release with the DMG first, then push appcast.xml.
set -euo pipefail
cd "${0:A:h}/.."
[[ -f local.env ]] && source local.env
export PATH="$HOME/.local/bin:$PATH"   # dmgbuild from pipx
: "${VERSION:?set VERSION, e.g. VERSION=1.0}"
# The release notes come from CHANGELOG.md: fail now, not after the build, if they aren't dated yet.
# RELEASE_TEST=1 (scripts/test-update.sh): only the DMG; no notes check, no feed.
[[ -z "${RELEASE_TEST:-}" ]] && python3 scripts/appcast.py "$VERSION" --check
[[ "${SIGN_IDENTITY:--}" == "-" ]] && { echo "Set SIGN_IDENTITY (Developer ID Application) for a release"; exit 1; }
VERSION=$VERSION ./build.sh
codesign --verify --deep --strict build/KEFControl.app

mkdir -p dist
DMG=dist/KEFControl-$VERSION.dmg
# Installer window: background art + icon layout, written by dmgbuild (no Finder scripting).
DMGBUILD="${DMGBUILD:-$(command -v dmgbuild || true)}"
[[ -z "$DMGBUILD" ]] && { echo "Needs dmgbuild: pipx install dmgbuild (or set DMGBUILD=/path/to/dmgbuild)"; exit 1; }
swiftc -O tools/make-dmg-background.swift -o build/make-dmg-background
build/make-dmg-background build/dmg
tiffutil -cathidpicheck build/dmg/background.png build/dmg/background@2x.png -out build/dmg/background.tiff 2>/dev/null
rm -f "$DMG"
"$DMGBUILD" -s scripts/dmg-settings.py -D app=build/KEFControl.app -D background=build/dmg/background.tiff "KEFControl" "$DMG"
codesign -s "$SIGN_IDENTITY" --timestamp "$DMG"

# Check the app as users get it: inside the finished DMG, and after a copy out of it.
MNT=$(mktemp -d)
hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$DMG" >/dev/null
trap 'hdiutil detach "$MNT" >/dev/null 2>&1 || true' EXIT
codesign --verify --deep --strict "$MNT/KEFControl.app"
COPY=$(mktemp -d); ditto "$MNT/KEFControl.app" "$COPY/KEFControl.app"
codesign --verify --deep --strict "$COPY/KEFControl.app"
rm -rf "$COPY"
hdiutil detach "$MNT" >/dev/null; trap - EXIT
echo "DMG app signature ok"

if [[ "${1:-}" == "--notarize" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "${NOTARY_PROFILE:-kefcontrol}" --wait
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
fi

[[ -n "${RELEASE_TEST:-}" ]] && exit 0
# Sign the final DMG (after stapling, which changes it) and add it to the feed.
python3 scripts/appcast.py "$VERSION" "$DMG" build/KEFControl.app
SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
echo
echo "SHA-256 $SHA"
echo "Next:"
echo "  1. gh release create v$VERSION $DMG --title \"KEFControl $VERSION\" --notes-file <notes with the SHA-256>"
echo "  2. git add appcast.xml && git commit -m \"Appcast: $VERSION\" && git push   (only after step 1)"
