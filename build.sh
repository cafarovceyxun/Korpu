#!/bin/bash
# Testləri işlədir və build/Korpu.app qurur.
#   ./build.sh           yalnız qur
#   ./build.sh install   qur, /Applications-a qoy və aç
# IDENTITY verilməsə, Apple Development sertifikatı, o da yoxdursa ad-hoc imza işlənir
# (ad-hoc qurmada «Bütün trafik» rejimi olmur).
set -euo pipefail
cd "$(dirname "$0")"
[ -x Vendor/xray ] || ./fetch-xray.sh
Engine/build.sh mac
# Quraşdırılmış tətbiqin imzası saxlanır: macOS «Bütün trafik» xidmətini yalnız qeydiyyatdakı imza növü ilə işə salır.
if [ "${1:-}" = install ] && [ -z "${IDENTITY:-}" ]; then
  OLD=$(codesign -dvv /Applications/Korpu.app 2>&1 | sed -n 's/^Authority=//p' | head -1)
  IDENTITY=$(security find-identity -v -p codesigning | awk -v n="\"$OLD\"" 'n != "\"\"" && index($0, n) {print $2; exit}')
fi
ID=${IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')}
SIGN=(codesign -f -o runtime -s "${ID:--}"); [ -z "${RELEASE:-}" ] || SIGN+=(--timestamp)

A=build/Korpu.app; M=$A/Contents/MacOS
rm -rf "$A"; mkdir -p "$M" "$A/Contents/Resources" "$A/Contents/Library/LaunchDaemons" build/Korpu.iconset
cp Vendor/xray "$M/"
"${SIGN[@]}" -i com.cafarovceyxun.korpu.xray "$M/xray"
cp Vendor/korpu-dns "$M/"
"${SIGN[@]}" -i com.cafarovceyxun.korpu.dns "$M/korpu-dns"
TEAM=$(codesign -dv "$M/xray" 2>&1 | sed -n 's/^TeamIdentifier=//p'); [ "$TEAM" != "not set" ] || TEAM=
echo "let signingTeam = \"$TEAM\"" > build/Team.swift

SW=(swiftc -swift-version 5 -target arm64-apple-macos14.0); SHARED=(Shared/*.swift build/Team.swift)
"${SW[@]}" -o build/tests "${SHARED[@]}" $(ls App/*.swift | grep -v KorpuApp.swift) Tests/main.swift & T=$!
"${SW[@]}" -O -o "$M/KorpuHelper" "${SHARED[@]}" Helper/main.swift & H=$!
( "${SW[@]}" -o build/icon Tools/icon.swift && build/icon build/Korpu.iconset && iconutil -c icns -o "$A/Contents/Resources/Korpu.icns" build/Korpu.iconset ) & I=$!
"${SW[@]}" -O -parse-as-library -o "$M/Korpu" "${SHARED[@]}" App/*.swift
wait $T; wait $H; wait $I
build/tests "$PWD/Vendor/xray"

cp Info.plist "$A/Contents/"; cp Vendor/Xray-LICENSE.txt LICENSE "$A/Contents/Resources/"
cp Helper/com.cafarovceyxun.korpu.helper.plist "$A/Contents/Library/LaunchDaemons/"
"${SIGN[@]}" -i com.cafarovceyxun.korpu.helper "$M/KorpuHelper"
"${SIGN[@]}" "$A"
codesign --verify --strict --deep "$A"

if [ "${1:-}" = install ]; then
  osascript -e 'if application id "com.cafarovceyxun.korpu" is running then tell application id "com.cafarovceyxun.korpu" to quit'
  for _ in $(seq 20); do pgrep -qf /Applications/Korpu.app/Contents/MacOS/Korpu || break; sleep 0.5; done
  rm -rf /Applications/Korpu.app; ditto "$A" /Applications/Korpu.app; open /Applications/Korpu.app
fi
echo "HAZIR: $A (komanda: ${TEAM:-yoxdur})"
