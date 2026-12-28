#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

scripts/build-app.sh

tmp=$(mktemp -d .build/dmg.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/volume"
ditto .build/Edit.app "$tmp/volume/Edit.app"
ln -s /Applications "$tmp/volume/Applications"

hdiutil create -volname Edit -srcfolder "$tmp/volume" -format UDZO "$tmp/Edit.dmg"
mv -f "$tmp/Edit.dmg" .build/Edit.dmg
echo "Готово: .build/Edit.dmg"
