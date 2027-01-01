#!/bin/zsh
# Bouwt de app. Gebruik: ./bouw.sh [Debug|Release]
set -e; cd "$(dirname "$0")"
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
# Alleen het beste model en het sprekersmodel gaan mee; de app laat niets te kiezen over. (Kopie zonder extra schijfruimte.)
rm -rf DerivedData/Modellen; mkdir -p DerivedData/Modellen; cp -c Modellen/Nemotron-3-Diarization-Q8_0.gguf Modellen/cohere-transcribe-2.0-Q8_0.gguf DerivedData/Modellen/
xcodegen >/dev/null
for s in ${=SCHEMAS:-Gesprekken}; do
  xcodebuild -project Gesprekken.xcodeproj -scheme $s -configuration ${1:-Debug} -derivedDataPath DerivedData build > DerivedData/$s.log 2>&1 && echo "$s gebouwd" || { grep -E '^/.*error:|^error:' DerivedData/$s.log | sort -u | cut -c1-240; exit 1; }
done
