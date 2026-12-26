#!/bin/bash
# dmg.sh <Korpu.app> <çıxış.dmg>
set -euo pipefail
S=$(mktemp -d); trap 'rm -rf "$S"' EXIT
ditto "$1" "$S/Korpu.app"; ln -s /Applications "$S/Applications"
rm -f "$2"
hdiutil create -quiet -volname "Körpü" -srcfolder "$S" -fs HFS+ -format UDZO "$2"
