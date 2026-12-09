#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build-app.sh
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
bundle="${PROCUE_BUNDLE_PATH:-$PWD/build/ProCue.app}"
package_name="ProCue-$version-macOS-Universal"
mkdir -p build
archive="$PWD/build/$package_name.zip"
# Sparkle's update archive contains just the application at its root.
ditto -c -k --sequesterRsrc --keepParent "$bundle" "$archive"
pushd build >/dev/null
shasum -a 256 "$package_name.zip" > "$package_name.zip.sha256"
popd >/dev/null
Scripts/build-dmg.sh
echo "Installer and update archive ready in build/"
