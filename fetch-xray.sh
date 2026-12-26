#!/bin/bash
# Rəsmi Xray-core buraxılışını endirir və yoxlama cəmini tutuşdurur.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=26.9.9
SHA=b7cf765d60ccc703853d4218c49a1eacc5bca764543b9540bdeaf45c951afc7d
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
curl -fL --progress-bar -o "$TMP/x.zip" "https://github.com/XTLS/Xray-core/releases/download/v$VERSION/Xray-macos-arm64-v8a.zip"
echo "$SHA  $TMP/x.zip" | shasum -a 256 -c -
mkdir -p Vendor
unzip -qo "$TMP/x.zip" xray LICENSE -d "$TMP"
mv "$TMP/xray" Vendor/xray; mv "$TMP/LICENSE" Vendor/Xray-LICENSE.txt; chmod 755 Vendor/xray
