#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

scripts/build-app.sh

tmp=$(mktemp -d .build/dmg.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/volume"
ditto .build/edit.app "$tmp/volume/edit.app"
ln -s /Applications "$tmp/volume/Applications"

hdiutil create -volname edit -srcfolder "$tmp/volume" -format UDZO "$tmp/edit.dmg"
mv -f "$tmp/edit.dmg" .build/edit.dmg
(cd .build && shasum -a 256 edit.dmg > edit.dmg.sha256)
echo "Created .build/edit.dmg and .build/edit.dmg.sha256"
