#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
destination="${1:-$root/build/Порядок.app}"
if [[ "$destination" != /* ]]; then destination="$PWD/$destination"; fi
test_database="${2:-}"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
arch="$(uname -m)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
bundle_id="local.poryadok.planner"
display_name="Порядок"
compiler_flags=(-parse-as-library -O -whole-module-optimization)
if [[ -n "$test_database" ]]; then
    bundle_id="local.poryadok.planner.qa"
    compiler_flags+=(-D PLANNER_VERIFY)
fi

mkdir -p "$destination/Contents/MacOS" "$destination/Contents/Resources"
xcrun swiftc -sdk "$sdk" -target "$arch-apple-macosx14.0" -module-cache-path "$scratch/module-cache" \
    "${compiler_flags[@]}" "$root"/src/*.swift \
    -lsqlite3 -o "$destination/Contents/MacOS/Poryadok"

cat > "$destination/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>ru</string>
    <key>CFBundleDisplayName</key><string>$display_name</string>
    <key>CFBundleName</key><string>$display_name</string>
    <key>CFBundleExecutable</key><string>Poryadok</string>
    <key>CFBundleIconFile</key><string>Planner.icns</string>
    <key>CFBundleIdentifier</key><string>$bundle_id</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.2.11</string>
    <key>CFBundleVersion</key><string>14</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
if [[ -n "$test_database" ]]; then
    plutil -insert PoryadokTestDatabase -string "$test_database" "$destination/Contents/Info.plist"
fi

xcrun swift -sdk "$sdk" -module-cache-path "$scratch/module-cache" "$root/MakeIcon.swift" \
    "$destination/Contents/Resources/Planner.icns"
xattr -dr com.apple.FinderInfo "$destination" 2>/dev/null || true
codesign --force --sign - "$destination"
codesign --verify --strict "$destination"
echo "$destination"
