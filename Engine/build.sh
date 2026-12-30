#!/bin/bash
# Telefon mühərrikini yığır: Vendor/Engine.xcframework və Vendor/engine.aar.
#   Engine/build.sh               hər ikisi
#   Engine/build.sh ios|android   yalnız biri
#   Engine/build.sh mac           Mac tətbiqinin köməkçisi: Vendor/korpu-dns
#   Engine/build.sh test          yalnız testlər (Vendor/xray lazımdır)
# Go yoxdursa Vendor/go qovluğuna endirilir, sistemə heç nə qurulmur.
set -euo pipefail
cd "$(dirname "$0")"
V=$(cd .. && mkdir -p Vendor && cd Vendor && pwd)
GO=1.27.5
SHA=fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0
if [ ! -x "$V/go/bin/go" ]; then
  curl -fL --progress-bar -o "$V/go.tgz" "https://go.dev/dl/go$GO.darwin-arm64.tar.gz"
  echo "$SHA  $V/go.tgz" | shasum -a 256 -c -
  tar xzf "$V/go.tgz" -C "$V"; rm "$V/go.tgz"
fi
export GOPATH=$V/gopath GOFLAGS=-modcacherw GOTOOLCHAIN=local PATH=$V/go/bin:$V/gopath/bin:$PATH
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
export JAVA_HOME=${JAVA_HOME:-/Applications/Android Studio.app/Contents/jbr/Contents/Home}
PATH=$JAVA_HOME/bin:$PATH
WHAT=${1:-all}
if [ "$WHAT" = test ]; then [ -x "$V/xray" ] || ../fetch-xray.sh; exec go test -count=1 .; fi
if [ "$WHAT" = mac ]; then exec go build -trimpath -ldflags "-s -w" -o "$V/korpu-dns" ./cmd/korpu-dns; fi
go install tool
# -checklinkname=0: Android-də şəbəkə siyahısını oxuyan asılılıq (wlynxg/anet) bunsuz bağlanmır
BIND=(gomobile bind -trimpath -ldflags "-s -w -checklinkname=0")
if [ "$WHAT" != android ]; then
  "${BIND[@]}" -target ios/arm64,iossimulator/arm64 -iosversion 17.0 -o "$V/Engine.xcframework" .
fi
if [ "$WHAT" != ios ]; then
  "${BIND[@]}" -target android/arm64,android/arm -androidapi 26 -javapkg com.cafarovceyxun.korpu -o "$V/engine.aar" .
fi
