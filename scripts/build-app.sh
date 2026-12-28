#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
version=$(sh scripts/version.sh)
# Keep the SDK version distinct from the deployment target for native toolbar styling.
swift build -c release -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$(xcrun --sdk macosx --show-sdk-version)"
stage=$(mktemp -d .build/app.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
contents="$stage/edit.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cp -R Sources/edit/caret.icns Sources/edit/Fonts Sources/edit/Icons "$contents/Resources/"
rsync -a --delete Sources/edit/Plugins/ "$contents/Resources/Plugins/"
cp -R .build/release/edit_MarkdownPlugin.bundle "$contents/Resources/"
cp .build/release/edit "$contents/MacOS/edit"
cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>edit</string>
<key>CFBundleIconFile</key><string>caret.icns</string>
<key>CFBundleIdentifier</key><string>local.edit.texteditor</string>
<key>CFBundleName</key><string>edit</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
swift scripts/finder-types.swift "$contents"
codesign --force --sign - "$stage/edit.app"
rsync -ac --delete "$stage/edit.app/" .build/edit.app/
