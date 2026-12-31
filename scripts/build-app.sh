#!/bin/zsh
# Builds dist/Smoosh.app, signed for this Mac only.
set -e
cd "${0:A:h}/.."
# Own build folder, so this can run alongside the tests.
swift build -c release --product Smoosh --scratch-path .build/app
APP=dist/Smoosh.app
rm -rf $APP; mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp Resources/Smoosh.icns $APP/Contents/Resources/
cp .build/app/release/Smoosh $APP/Contents/MacOS/
cat > $APP/Contents/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.crackedresearcher.smoosh</string>
<key>CFBundleName</key><string>Smoosh</string>
<key>CFBundleExecutable</key><string>Smoosh</string>
<key>CFBundleIconFile</key><string>Smoosh</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.1</string>
<key>CFBundleVersion</key><string>3</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
# Debug info holds full folder paths from this Mac.
strip -S -x $APP/Contents/MacOS/Smoosh 2>/dev/null
if grep -qa "$HOME" $APP/Contents/MacOS/Smoosh; then echo "error: the app still contains $HOME" >&2; exit 1; fi
codesign --force --sign - $APP
ditto -c -k --norsrc --keepParent $APP dist/Smoosh.zip
echo "Built $APP and dist/Smoosh.zip"
