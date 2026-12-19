#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-simulator}
case "$mode" in
    simulator|ipa) ;;
    *) echo "Usage: $0 simulator|ipa" >&2; exit 2 ;;
esac
command -v xcodebuild >/dev/null || { echo '请使用安装 Xcode 16+ 的 Mac' >&2; exit 1; }
swift test --package-path Modules
base=(-project SmartAttendance.xcodeproj -scheme SmartAttendance -derivedDataPath "$PWD/build/Derived")
if [[ "$mode" == simulator ]]; then
    xcodebuild "${base[@]}" -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
    test -d build/Derived/Build/Products/Debug-iphonesimulator/SmartAttendance.app
    exit
fi
: "${TEAM_ID:?set TEAM_ID}"
: "${BUNDLE_ID:?set BUNDLE_ID}"
method=${METHOD:-debugging}
case "$method" in
    debugging|release-testing|app-store-connect) ;;
    *) echo "Unsupported export method" >&2; exit 2 ;;
esac
[[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ && "$BUNDLE_ID" =~ ^[A-Za-z0-9.-]+$ ]] || exit 2
output=$(mktemp -d "$PWD/build-ipa.XXXXXX")
archive="$output/SmartAttendance.xcarchive"
options="$output/ExportOptions.plist"
plutil -create xml1 "$options"
plutil -insert method -string "$method" "$options"
plutil -insert signingStyle -string automatic "$options"
plutil -insert teamID -string "$TEAM_ID" "$options"
plutil -insert destination -string export "$options"
plutil -insert manageAppVersionAndBuildNumber -bool NO "$options"
xcodebuild "${base[@]}" -configuration Release -destination 'generic/platform=iOS' \
    -allowProvisioningUpdates -archivePath "$archive" DEVELOPMENT_TEAM="$TEAM_ID" \
    PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" CODE_SIGN_STYLE=Automatic archive
xcodebuild -exportArchive -allowProvisioningUpdates -archivePath "$archive" \
    -exportOptionsPlist "$options" -exportPath "$output/export"
files=("$output"/export/*.ipa)
test -s "${files[0]}"
unzip -tq "${files[0]}"
shasum -a 256 "${files[0]}"
