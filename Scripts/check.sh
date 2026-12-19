#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift --version
swiftc -frontend -parse -target arm64-apple-ios17.0 Sources/*.swift Modules/Sources/*/*.swift
plutil -lint -- SmartAttendance.xcodeproj/project.pbxproj Resources/PrivacyInfo.xcprivacy
bash -n Scripts/build.sh
if grep -En 'CLLocationManager|import Rules|openURL|attendance-v1' Modules/Sources/{LabUI,Playback}/*.swift ||
   grep -En 'import Playback|testLat|testLon|lab-v1|import LabUI' Sources/LocationService.swift Modules/Sources/Rules/*.swift; then
    echo 'Unexpected dependency across location modules' >&2; exit 1
fi
swift test --package-path Modules -c release
