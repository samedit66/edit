#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# Keep the SDK version distinct from the deployment target for native toolbar styling.
swift build -c release -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$(xcrun --sdk macosx --show-sdk-version)"
contents=.build/Edit.app/Contents
mkdir -p "$contents/MacOS" "$contents/Resources"
cp -R Sources/edit/Edit.icns Sources/edit/Fonts Sources/edit/Icons "$contents/Resources/"
rsync -a --delete Sources/edit/Plugins/ "$contents/Resources/Plugins/"
cp -R .build/release/Edit_MarkdownPlugin.bundle "$contents/Resources/"
cp .build/release/edit "$contents/MacOS/edit"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>edit</string>
<key>CFBundleIconFile</key><string>Edit.icns</string>
<key>CFBundleIdentifier</key><string>local.edit.texteditor</string>
<key>CFBundleName</key><string>Edit</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --sign - .build/Edit.app
