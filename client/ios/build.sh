#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(node -p "require('./package.json').version")"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
sdk=iphoneos
target=arm64-apple-ios16.0
platform=iPhoneOS
if [[ "${1:-}" == "--simulator" ]]; then
    sdk=iphonesimulator
    target="$(uname -m)-apple-ios16.0-simulator"
    platform=iPhoneSimulator
fi
app="$temp/Payload/Poryadok.app"
mkdir -p "$app"
cp -R dist/www "$app/"
cp ios/Info.plist "$app/Info.plist"
plutil -insert CFBundleShortVersionString -string "$version" "$app/Info.plist"
plutil -insert CFBundleSupportedPlatforms -json "[\"$platform\"]" "$app/Info.plist"
plutil -lint "$app/Info.plist"
cp dist/apple-120.png "$app/Icon60@2x.png"
cp dist/apple-180.png "$app/Icon60@3x.png"
cp dist/apple-152.png "$app/Icon76@2x~ipad.png"
cp dist/apple-167.png "$app/Icon83.5@2x~ipad.png"
xcrun --sdk "$sdk" swiftc -parse-as-library -O -module-name Poryadok -target "$target" \
    -sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" -module-cache-path "$PWD/build/ios-cache" \
    ios/Planner.swift -o "$app/Poryadok"
if [[ "$sdk" == iphonesimulator ]]; then
    codesign --force --sign - "$app"
    ditto "$app" dist/Poryadok.app
else
    out="$PWD/dist/Poryadok-$version-iOS-unsigned.ipa"
    (cd "$temp" && ditto -c -k --norsrc --keepParent Payload "$out")
    unzip -tq "$out"
fi
