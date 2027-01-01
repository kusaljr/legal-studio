#!/bin/sh
# Builds "build/Legal Studio.app", which can be copied to another Mac with the same kind of chip.
set -e
cd "$(dirname "$0")/.."
blood build -o build/legal-studio
app="build/Legal Studio.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/icon.iconset
cp build/legal-studio "$app/Contents/MacOS/Legal Studio"
for side in 16 32 128 256 512; do
    sips -z $side $side mac/icons/app.png --out "build/icon.iconset/icon_${side}x${side}.png" >/dev/null
    sips -z $((side * 2)) $((side * 2)) mac/icons/app.png --out "build/icon.iconset/icon_${side}x${side}@2x.png" >/dev/null
done
iconutil -c icns build/icon.iconset -o "$app/Contents/Resources/app.icns"
rm -r build/icon.iconset
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>np.legal-studio</string>
<key>CFBundleName</key><string>Legal Studio</string>
<key>CFBundleExecutable</key><string>Legal Studio</string>
<key>CFBundleIconFile</key><string>app</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Shares a client's files with a device that scanned the code.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Adds files sent by AirDrop to the client while the code is on screen.</string>
</dict></plist>
P
codesign --force --sign - "$app"
echo "$app"
