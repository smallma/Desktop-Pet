#!/bin/zsh
set -eu
set -o pipefail
umask 077
cd "${0:A:h:h}"
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { print -u2 '需要 Apple Silicon macOS'; exit 1; }
xcrun --find swiftc >/dev/null
mkdir -p build
dir="$(mktemp -d "$PWD/build/local.XXXXXXXX")"
app="$dir/Desktop Pet.app"
bin="$app/Contents/MacOS/DesktopPetShare"
resources="$app/Contents/Resources/Skins/cat"
mkdir -p "$app/Contents/MacOS" "$resources"
for f in pet-atlas.png pet-atlas.json thumbnail.png; do
    cp -X "assets/skins/cat/$f" "$resources/"
done
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DesktopPetShare</string>
<key>CFBundleIdentifier</key><string>local.desktop-pet.share</string>
<key>CFBundleName</key><string>Desktop Pet</string>
<key>CFBundleDisplayName</key><string>桌面夥伴</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSCalendarsUsageDescription</key><string>讀取本機行事曆以提供會議提醒。</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>讀取本機行事曆以提供會議提醒。</string>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist" >&2
xcrun swiftc -parse-as-library -swift-version 5 -target arm64-apple-macos13.0 \
    -module-cache-path "$PWD/build/ModuleCache" -j 4 Sources/*.swift -o "$bin" \
    -framework AppKit -framework QuartzCore -framework ApplicationServices -framework EventKit \
    -framework Security -framework ScreenCaptureKit -framework Vision -framework UserNotifications
codesign --force --sign "${DESKTOP_PET_SIGNING_IDENTITY:--}" --identifier local.desktop-pet.share --timestamp=none "$app"
codesign --verify --strict "$app"
"$bin" --self-check >&2
print -r -- "$app"
