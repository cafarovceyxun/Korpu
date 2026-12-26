#!/bin/bash
# Paylaşmaq üçün DMG: Developer ID imzası + Apple təsdiqi (notarization).
# Bir dəfəlik hazırlıq:
#   1. Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application
#   2. xcrun notarytool store-credentials korpu
set -euo pipefail
cd "$(dirname "$0")"
PROFILE=${NOTARY_PROFILE:-korpu}
ID=$(security find-identity -v -p codesigning | awk '/Developer ID Application/{print $2; exit}')
[ -n "$ID" ] || { echo "Developer ID Application sertifikatı yoxdur (faylın əvvəlinə baxın)."; exit 1; }
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null || { echo "Notarization girişi yoxdur: xcrun notarytool store-credentials $PROFILE"; exit 1; }
RELEASE=1 IDENTITY=$ID ./build.sh
V=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)
D=build/Korpu-$V.dmg
./Tools/dmg.sh build/Korpu.app "$D"
codesign -f --timestamp -s "$ID" "$D"
xcrun notarytool submit "$D" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$D"
spctl -a -t open --context context:primary-signature -v "$D"
shasum -a 256 "$D" | tee "$D.sha256"
