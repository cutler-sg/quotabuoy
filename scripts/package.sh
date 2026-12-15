#!/bin/bash
# Verify a Developer ID export before submitting it to Apple and packaging the result.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${QUOTABUOY_OUTPUT:-$PWD/.build/distribution}"
app="$out/export/QuotaBuoy.app"
widget="$app/Contents/PlugIns/QuotaWidget.appex"
verify() {
  local path="$1" identifier="$2" signature
  signature=$(codesign -dv --verbose=4 "$path" 2>&1)
  grep -Fxq "Identifier=$identifier" <<< "$signature"
  grep -q '^Authority=Developer ID Application:' <<< "$signature"
  grep -q '^Timestamp=' <<< "$signature"
  grep -q '(runtime)' <<< "$signature"
  codesign --verify --strict --all-architectures "$path"
}
verify "$app" sg.cutler.QuotaBuoy
verify "$widget" sg.cutler.QuotaBuoy.Widget
test -z "$(plutil -extract TrustedProxy raw "$app/Contents/Info.plist")"
test "$(plutil -extract RouterEnabled raw "$app/Contents/Info.plist")" = NO
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
name="QuotaBuoy-$version-macOS.zip"
cd "$out"
ditto -c -k --keepParent "$app" submission.zip
xcrun notarytool submit submission.zip --wait "$@"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --strict --deep --all-architectures "$app"
spctl --assess --type execute --verbose=2 "$app"
ditto -c -k --keepParent "$app" "$name"
shasum -a 256 "$name" > "$name.sha256"
