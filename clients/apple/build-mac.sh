#!/bin/sh
# Local Apple Silicon build for the development kit. No Developer ID is used.
set -eu
cd "$(dirname "$0")"
sh prepare.sh
swift build --jobs 4 -c release --product Staya
bin="$(swift build -c release --show-bin-path)"
out=../../build/StayaLab.app
mkdir -p "$out/Contents/MacOS"
mkdir -p "$out/Contents/Resources"
cp .vendor/secp256k1-0.6.0/COPYING "$out/Contents/Resources/libsecp256k1-LICENSE.txt"
cp .vendor/mldsa-native-2.1.0/LICENSE "$out/Contents/Resources/mldsa-native-LICENSE.txt"
cp ThirdPartyNotices.txt "$out/Contents/Resources/ThirdPartyNotices.txt"
cp "$bin/Staya" "$out/Contents/MacOS/Staya"
# Strip local compiler paths before applying the final bundle signature.
/usr/bin/strip -S -x "$out/Contents/MacOS/Staya"
cat > "$out/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
<key>CFBundleName</key><string>Staya Lab</string>
<key>CFBundleDisplayName</key><string>Staya Lab</string>
<key>CFBundleIdentifier</key><string>works.relux.staya.lab</string>
<key>CFBundleExecutable</key><string>Staya</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict>
</plist>
PLIST
codesign --force --sign - "$out"
codesign --verify --strict "$out"
echo "Ready at build/StayaLab.app"
