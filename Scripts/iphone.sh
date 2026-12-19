#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodebuild >/dev/null || { echo '需要 macOS 和 Xcode' >&2; exit 1; }
out=$(mktemp -d "$PWD/build-ipa.XXXXXX")
xcodebuild -project SmartAttendance.xcodeproj -scheme SmartAttendance \
  -configuration Release -destination 'generic/platform=iOS' -sdk iphoneos \
  -derivedDataPath "$out/Derived" CODE_SIGNING_ALLOWED=NO build
app="$out/Derived/Build/Products/Release-iphoneos/SmartAttendance.app"
test "$(plutil -extract DTPlatformName raw "$app/Info.plist")" = iphoneos
xcrun lipo "$app/SmartAttendance" -verify_arch arm64
mkdir "$out/Payload"
ditto "$app" "$out/Payload/SmartAttendance.app"
cd "$out"
zip -qry SmartAttendance-unsigned.ipa Payload
unzip -tq SmartAttendance-unsigned.ipa
shasum -a 256 SmartAttendance-unsigned.ipa
echo "未签名，需要签名才能安装：$out/SmartAttendance-unsigned.ipa"
