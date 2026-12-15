#!/bin/bash
# Optional arguments go to xcodebuild, e.g. -allowProvisioningUpdates for managed signing.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${QUOTABUOY_OUTPUT:-$PWD/.build/distribution}"
archive="$out/QuotaBuoy.xcarchive"
team=$(plutil -extract ApplicationProperties.Team raw "$archive/Info.plist")
options="$out/ExportOptions.plist"
plutil -create xml1 "$options"
plutil -insert method -string developer-id "$options"
plutil -insert teamID -string "$team" "$options"
plutil -insert signingStyle -string automatic "$options"
plutil -insert iCloudContainerEnvironment -string Production "$options"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" \
  -exportOptionsPlist "$options" "$@"
