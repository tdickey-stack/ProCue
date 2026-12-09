#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bundle="${PROCUE_BUNDLE_PATH:-$PWD/build/ProCue.app}"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$bundle/Contents/Info.plist")
if [ ! -x .build/dmg-tools/bin/dmgbuild ]; then
    python3 -m venv .build/dmg-tools
    .build/dmg-tools/bin/pip install -r Scripts/dmg-requirements.txt
fi
mkdir -p build
image="$PWD/build/ProCue-$version-macOS-Universal.dmg"
.build/dmg-tools/bin/dmgbuild -s Scripts/dmg-settings.py -D "app=$bundle" ProCue "$image"
hdiutil verify "$image"
pushd build >/dev/null
shasum -a 256 "ProCue-$version-macOS-Universal.dmg" > "ProCue-$version-macOS-Universal.dmg.sha256"
popd >/dev/null
echo "Drag-to-Applications installer: $image"
