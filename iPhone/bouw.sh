#!/bin/zsh
# Bouwt voor de simulator, zonder ondertekening.
set -e; cd "$(dirname "$0")"; export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; mkdir -p DerivedData; xcodegen >/dev/null
xcodebuild -project ManolloIphone.xcodeproj -scheme ManolloIphone -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath DerivedData ARCHS=arm64 build > DerivedData/bouw.log 2>&1 && echo gebouwd || { grep -E "error:" DerivedData/bouw.log | sort -u | cut -c1-260 | head -20; exit 1; }
