#!/bin/zsh
# Build a signed, universal KEFControl.app and package it as a drag-to-install DMG.
#
#   VERSION=1.0 scripts/release.sh              -> dist/KEFControl-1.0.dmg
#   VERSION=1.0 scripts/release.sh --notarize   also notarize + staple the DMG (needs a notarytool
#                                               keychain profile: NOTARY_PROFILE, default "kefcontrol")
set -euo pipefail
cd "${0:A:h}/.."
[[ -f local.env ]] && source local.env
: "${VERSION:?set VERSION, e.g. VERSION=1.0}"
[[ "${SIGN_IDENTITY:--}" == "-" ]] && { echo "Set SIGN_IDENTITY (Developer ID Application) for a release"; exit 1; }
VERSION=$VERSION ./build.sh
codesign --verify --deep --strict build/KEFControl.app

mkdir -p dist
DMG=dist/KEFControl-$VERSION.dmg
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R build/KEFControl.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "KEFControl" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$DMG"
codesign -s "$SIGN_IDENTITY" --timestamp "$DMG"

if [[ "${1:-}" == "--notarize" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "${NOTARY_PROFILE:-kefcontrol}" --wait
  xcrun stapler staple "$DMG"
fi
shasum -a 256 "$DMG"
