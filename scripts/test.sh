#!/bin/zsh
# Unit tests for the decisions in Sources/Logic (stay-on, display grace, USB loader, power-on volume,
# redaction, scroll steps, release notes). No host app: nothing launches and no speaker is touched.
set -euo pipefail
cd "${0:A:h}/.."
xcodegen generate --quiet >/dev/null
xcodebuild test -project KEFControl.xcodeproj -scheme KEFControlTests -destination 'platform=macOS' \
  -derivedDataPath build/dt CODE_SIGNING_ALLOWED=NO 2>&1 \
  | grep -E "^/.*error:|^error:|Test Case .* (passed|failed)|Executed|TEST (SUCCEEDED|FAILED)" | grep -v DVTPlugIn | sed -E 's/^.*Test Case .-\[KEFControlTests\.//; s/\]. / /'
