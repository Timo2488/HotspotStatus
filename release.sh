#!/bin/zsh
# Baut HotspotStatus für Apple Silicon und Intel und packt es als ZIP für ein
# GitHub-Release in dist/. Die App im Projektordner bleibt unberührt.
set -euo pipefail
cd "${0:A:h}"
source ./version.conf

rm -rf build
HOTSPOTSTATUS_OUT="$PWD/build" HOTSPOTSTATUS_ARCHS="arm64 x86_64" HOTSPOTSTATUS_NO_OPEN=1 ./build.sh
NAME="$APP_VERSION${RELEASE_CHANNEL:+ $RELEASE_CHANNEL}"
mkdir -p dist
ZIP="dist/HotspotStatus-${NAME// /-}.zip"
rm -f "$ZIP"
ditto -c -k --keepParent build/HotspotStatus.app "$ZIP"   # ditto behält Signatur und Rechte
echo
echo "Release-Paket: $PWD/$ZIP ($(du -h "$ZIP" | cut -f1 | tr -d ' '))"
echo "SHA-256:       $(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
