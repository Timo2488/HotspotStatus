#!/bin/zsh
set -e
cd "${0:A:h}"
# Einstellungen für release.sh, beim normalen Bauen nicht nötig:
#   HOTSPOTSTATUS_OUT      Zielordner (Standard: dieser Ordner)
#   HOTSPOTSTATUS_ARCHS    z. B. "arm64 x86_64" (Standard: nur dieser Mac)
#   HOTSPOTSTATUS_NO_OPEN  gesetzt = App danach nicht starten
# Mit eigenem Zertifikat signieren: HOTSPOTSTATUS_SIGN_IDENTITY="Name" ./build.sh
OUT="${HOTSPOTSTATUS_OUT:-$PWD}"
APP="$OUT/HotspotStatus.app"
ARCHS=(${=HOTSPOTSTATUS_ARCHS:-$(uname -m)})
# Version und Buildnummer zentral verwalten.
source "./version.conf"
# Mindestversion laut README; ohne Angabe baut swiftc nur für die installierte macOS-Version.
MIN_MACOS="13.0"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.hotspotstatus.v3</string>
<key>CFBundleExecutable</key><string>HotspotStatus</string>
<key>CFBundleName</key><string>HotspotStatus</string>
<key>CFBundleDisplayName</key><string>HotspotStatus</string>
<key>CFBundleShortVersionString</key><string>${APP_VERSION}</string>
<key>CFBundleVersion</key><string>${APP_BUILD}</string>
<key>HSReleaseChannel</key><string>${RELEASE_CHANNEL}</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>NSHumanReadableCopyright</key><string>© 2026 Timo Heinsohn</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# PNGs are generated on other platforms too; iconutil is a macOS system tool.
iconutil -c icns AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
for arch in $ARCHS; do
  target="$arch-apple-macos$MIN_MACOS"
  xcrun clang -O2 -fobjc-arc -target "$target" -c HotspotBridge.m -o "$TMP/HotspotBridge-$arch.o"
  xcrun swiftc -O -target "$target" -import-objc-header HotspotBridge.h -framework AppKit -framework ServiceManagement -framework CoreWLAN *.swift "$TMP/HotspotBridge-$arch.o" -o "$TMP/HotspotStatus-$arch"
done
lipo -create "$TMP"/HotspotStatus-* -output "$APP/Contents/MacOS/HotspotStatus"
# Ad-hoc signing allows macOS to identify the bundle for SMAppService.
codesign --force --deep --sign "${HOTSPOTSTATUS_SIGN_IDENTITY:--}" "$APP"
echo "Fertig: $APP"
[[ -n "${HOTSPOTSTATUS_NO_OPEN:-}" ]] || open "$APP"
