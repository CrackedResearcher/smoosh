#!/bin/zsh
# Builds dist/JellyTile.app, signed for this Mac only.
set -e
cd "${0:A:h}/.."
# Own build folder, so this can run alongside the tests.
swift build -c release --product JellyTile --scratch-path .build/app
APP=dist/JellyTile.app
rm -rf $APP; mkdir -p $APP/Contents/MacOS
cp .build/app/release/JellyTile $APP/Contents/MacOS/
cat > $APP/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.crackedresearcher.jellytile</string>
<key>CFBundleName</key><string>JellyTile</string>
<key>CFBundleExecutable</key><string>JellyTile</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force --sign - $APP
echo "Built $APP"
