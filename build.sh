#!/bin/zsh
# Build mokabar.app and install it in ~/Applications.
set -e
cd "${0:A:h}"
app=$(mktemp -d)/mokabar.app  # outside Desktop: iCloud xattrs break codesign
mkdir -p $app/Contents/MacOS $app/Contents/Resources
swiftc -O -target arm64-apple-macos14.0 -parse-as-library Sources/*.swift -o $app/Contents/MacOS/mokabar
cp art/frames/*.png art/gurgle.wav art/closed.wav $app/Contents/Resources/
icons=${app:h}/Moka.iconset && mkdir -p $icons
$app/Contents/MacOS/mokabar --iconset $icons  # the app draws its own icon
iconutil -c icns $icons -o $app/Contents/Resources/mokabar.icns
cat > $app/Contents/Info.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>mokabar</string>
  <key>CFBundleIdentifier</key><string>com.gengiord.moka</string>
  <key>CFBundleName</key><string>mokabar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.1.0</string>
  <key>CFBundleIconFile</key><string>mokabar</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
codesign --force --sign - $app
mkdir -p ~/Applications
pkill -f '(Moka|mokabar).app/Contents/MacOS/(Moka|mokabar)$' || true  # the app only, not its --mcp servers
rm -rf ~/Applications/mokabar.app ~/Applications/Moka.app && cp -R $app ~/Applications/
open ~/Applications/mokabar.app
echo "installed: ~/Applications/mokabar.app"
# CLI: link the same executable into the first writable folder of PATH
for d in /opt/homebrew/bin /usr/local/bin ~/.local/bin; do
  if [[ -w $d && ":$PATH:" == *":$d:"* ]]; then ln -sf ~/Applications/mokabar.app/Contents/MacOS/mokabar $d/mokabar && echo "cli: $d/mokabar"; break; fi
done
