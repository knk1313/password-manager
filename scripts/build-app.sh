#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

version="${VERSION:-0.1.0}"
identity="${CODESIGN_IDENTITY:--}"
dist="dist"
app="$dist/Password Manager.app"

swift build -c release --product PasswordManager
swift build -c release --product pm
bin="$(swift build -c release --show-bin-path)"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/PasswordManager" "$app/Contents/MacOS/PasswordManager"
cp "$bin/pm" "$dist/pm"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ja</string>
    <key>CFBundleExecutable</key>
    <string>PasswordManager</string>
    <key>CFBundleIdentifier</key>
    <string>com.knk1313.password-manager</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Password Manager</string>
    <key>CFBundleDisplayName</key>
    <string>Password Manager</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${version}</string>
    <key>CFBundleVersion</key>
    <string>${version}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --options runtime --sign "$identity" "$app"
codesign --force --options runtime --sign "$identity" "$dist/pm"
codesign --verify --strict "$app"

echo "$app"
echo "$dist/pm"
