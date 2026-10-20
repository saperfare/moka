#!/bin/zsh
# Build CaffeineBar.app and install it in ~/Applications.
set -e
cd "${0:A:h}"
app=$(mktemp -d)/CaffeineBar.app  # outside Desktop: iCloud xattrs break codesign
mkdir -p $app/Contents/MacOS
swiftc -O -parse-as-library CaffeineBar.swift -o $app/Contents/MacOS/CaffeineBar
cat > $app/Contents/Info.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>CaffeineBar</string>
  <key>CFBundleIdentifier</key><string>com.gengiord.caffeinebar</string>
  <key>CFBundleName</key><string>CaffeineBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
codesign --force --sign - $app
mkdir -p ~/Applications
pkill -x CaffeineBar || true
rm -rf ~/Applications/CaffeineBar.app && cp -R $app ~/Applications/
open ~/Applications/CaffeineBar.app
echo "installed: ~/Applications/CaffeineBar.app"
