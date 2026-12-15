#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your Apple team ID}"
out="${QUOTABUOY_OUTPUT:-$PWD/.build/distribution}"
mkdir -p "$out"
xcodegen generate --spec mac.yml
xcodebuild -quiet -project QuotaBuoy.xcodeproj -scheme QuotaBuoy -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$out/QuotaBuoy.xcarchive" \
  -derivedDataPath "$out/DerivedData" DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
  TRUSTED_PROXY= ROUTER_ENABLED=NO ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" \
  "$@" archive
app="$out/QuotaBuoy.xcarchive/Products/Applications/QuotaBuoy.app"
test -z "$(plutil -extract TrustedProxy raw "$app/Contents/Info.plist")"
test "$(plutil -extract RouterEnabled raw "$app/Contents/Info.plist")" = NO
test -s "$app/Contents/Resources/QuotaBuoy.icns"
for binary in "$app/Contents/MacOS/QuotaBuoy" "$app/Contents/PlugIns/QuotaWidget.appex/Contents/MacOS/QuotaWidget"; do
  architectures=$(lipo -archs "$binary")
  for arch in arm64 x86_64; do
    grep -qw "$arch" <<< "$architectures"
  done
done
