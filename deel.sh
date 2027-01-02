#!/bin/zsh
# Maakt de testversie om weg te geven: geen ontwikkelaarsnummer, niet door Apple gekeurd, eigen naam en eigen lege kluis.
# Er gaat niets naar buiten. Uitkomst: uitgave/Manollo-testversie-<versie>.dmg
set -eu; cd "$(dirname "$0")"; export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
N="Manollo testversie"; A="$PWD/DerivedData/Build/Products/Delen/$N.app"; D=$PWD/DerivedData/dmg
rm -rf DerivedData/Modellen; mkdir -p DerivedData/Modellen uitgave; cp -c Modellen/Nemotron-3-Diarization-Q8_0.gguf Modellen/cohere-transcribe-2.0-Q8_0.gguf DerivedData/Modellen/
xcodegen >/dev/null; rm -rf "${A:?}"
xcodebuild -project Gesprekken.xcodeproj -scheme Gesprekken -configuration Delen -derivedDataPath DerivedData build > DerivedData/Delen.log 2>&1 || { grep -E 'error:' DerivedData/Delen.log | sort -u | cut -c1-240; exit 1; }
codesign --verify --strict --deep "$A"
codesign -dv "$A" 2>&1 | grep -q "TeamIdentifier=not set"
# Alleen het ophaalonderdeel mag internet op, de ontvanger alleen het eigen netwerk, en niets mag als testbouw de deur uit.
O="$A/Contents/XPCServices/Ophaler.xpc"; codesign -d --entitlements - "$O" 2>/dev/null | grep -q network.client
R="$A/Contents/XPCServices/Ontvanger.xpc"; codesign -d --entitlements - "$R" 2>/dev/null | grep -q network.server
for p in "$A" "$A"/Contents/Helpers/*(N); do if codesign -d --entitlements - "$p" 2>/dev/null | grep -qE "network\.(client|server)"; then echo "Internetrecht op de verkeerde plek: $p"; exit 1; fi; done
if codesign -d --entitlements - "$O" 2>/dev/null | grep -q get-task-allow || grep -q "127.0.0.1:48799" "$O/Contents/MacOS/Ophaler"; then echo "Het ophaalonderdeel is een testbouw."; exit 1; fi
V=$(plutil -extract CFBundleShortVersionString raw "$A/Contents/Info.plist"); U=$PWD/uitgave/Manollo-testversie-$V.dmg
rm -rf "${D:?}"; mkdir -p "$D"; cp -Rc "$A" "$D/"; ln -s /Applications "$D/Programma's"; cp "Lees mij.txt" "$D/"; xattr -cr "$D"
hdiutil create -quiet -ov -volname "$N" -srcfolder "$D" -fs APFS -format ULFO "$U"; rm -rf "${D:?}"
hdiutil verify -quiet "$U"; ls -lh "$U" | awk '{print $5}'; echo "$U"
