#!/bin/zsh
# Build Moka.app and install it in ~/Applications.
set -e
cd "${0:A:h}"
app=$(mktemp -d)/Moka.app  # outside Desktop: iCloud xattrs break codesign
mkdir -p $app/Contents/MacOS
swiftc -O -target arm64-apple-macos14.0 -parse-as-library Moka.swift -o $app/Contents/MacOS/Moka
cat > $app/Contents/Info.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Moka</string>
  <key>CFBundleIdentifier</key><string>com.gengiord.moka</string>
  <key>CFBundleName</key><string>Moka</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
codesign --force --sign - $app
mkdir -p ~/Applications
pkill -x Moka || true
rm -rf ~/Applications/Moka.app && cp -R $app ~/Applications/
open ~/Applications/Moka.app
echo "installed: ~/Applications/Moka.app"
