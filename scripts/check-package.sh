#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
version=$(sh scripts/version.sh)
test "$(.build/release/edit --version)" = "edit $version"
dir=${1:-.build}
(cd "$dir" && shasum -a 256 -c edit.dmg.sha256)
hdiutil verify "$dir/edit.dmg" >/dev/null

tmp=$(mktemp -d)
cleanup() {
  if [ -d "$tmp/volume" ]; then
    hdiutil detach "$tmp/volume" >/dev/null || return 1
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
hdiutil attach -readonly -nobrowse -mountpoint "$tmp/volume" "$dir/edit.dmg" >/dev/null
test "$(readlink "$tmp/volume/Applications")" = /Applications
app="$tmp/Applications/edit.app"
ditto "$tmp/volume/edit.app" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
plist="$app/Contents/Info.plist"
for key in CFBundleShortVersionString CFBundleVersion; do
  test "$(plutil -extract "$key" raw "$plist")" = "$version"
done
test "$(plutil -extract LSMinimumSystemVersion raw "$plist")" = 14.0
bin="$app/Contents/MacOS/edit"
test "$("$bin" --version)" = "edit $version"
"$bin" --help | grep -q 'Usage: edit'
resources="$app/Contents/Resources"
for path in caret.icns Fonts/LICENSE.txt Icons/Eiffel-LICENSE.txt Icons/Seti-LICENSE.txt \
  Plugins/Markdown/manifest.json edit_MarkdownPlugin.bundle/Contents/Resources/emoji.json \
  edit_MarkdownPlugin.bundle/Contents/Resources/cmark-COPYING.txt \
  edit_MarkdownPlugin.bundle/Contents/Resources/gemoji-LICENSE.txt; do
  test -s "$resources/$path" || { echo "Missing resource: $path" >&2; exit 1; }
done
echo "Verified edit $version ($(lipo -archs "$bin")) from the disk image"
