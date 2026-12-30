#!/bin/bash
# Paylaşmaq üçün imzalı APK: build/Korpu-<versiya>.apk
# İmza açarı ~/.android/korpu-release.jks faylındadır, parolu Keychain-də («korpu-android»). Yoxdursa, ilk dəfə yaradılır.
# Açar itərsə, telefondakı tətbiqi yeniləmək olmur: faylın və parolun ehtiyat nüsxəsini saxlayın.
set -euo pipefail
cd "$(dirname "$0")"
export JAVA_HOME=${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}
SDK=${ANDROID_HOME:-$HOME/Library/Android/sdk}
export KORPU_KEYSTORE=$HOME/.android/korpu-release.jks
if [ ! -f "$KORPU_KEYSTORE" ]; then
  export KORPU_PASSWORD=$(openssl rand -hex 24)
  security add-generic-password -U -a korpu -s korpu-android -w "$KORPU_PASSWORD"
  "$JAVA_HOME/bin/keytool" -genkeypair -keystore "$KORPU_KEYSTORE" -alias korpu -keyalg RSA -keysize 4096 -validity 10950 \
    -dname "CN=Korpu" -storepass:env KORPU_PASSWORD -keypass:env KORPU_PASSWORD
  chmod 600 "$KORPU_KEYSTORE"
fi
export KORPU_PASSWORD=$(security find-generic-password -a korpu -s korpu-android -w)
[ -f ../Vendor/engine.aar ] || ../Engine/build.sh android
./gradlew -q --no-configuration-cache :app:assembleRelease
A=app/build/outputs/apk/release/app-release.apk
B=$(ls -d "$SDK"/build-tools/* | tail -1)
V=$("$B/aapt2" dump badging "$A" | sed -n "s/.*versionName='\([^']*\)'.*/\1/p" | head -1)
mkdir -p ../build; O=../build/Korpu-$V.apk; cp "$A" "$O"
"$B/apksigner" verify --print-certs "$O" | grep -E "DN|SHA-256"
(cd ../build && shasum -a 256 "Korpu-$V.apk" | tee "Korpu-$V.apk.sha256")
