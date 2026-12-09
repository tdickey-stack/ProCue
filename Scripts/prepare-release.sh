#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
public_key=$(/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' Resources/Info.plist)
account=tv.crosspointe.ProCue
if [ "$(Vendor/Sparkle/bin/generate_keys --account "$account" -p)" != "$public_key" ]; then
    echo "The Keychain signing key does not match ProCue's public key." >&2; exit 1
fi
notes="Docs/Releases/$version.md"
test -f "$notes" || { echo "Missing $notes" >&2; exit 1; }
PROCUE_BUNDLE_PATH="$PWD/.build/distribution/ProCue.app" Scripts/package-app.sh
stage="$PWD/build/releases/$version"
mkdir -p "$stage"
name="ProCue-$version-macOS-Universal"
cp "build/$name.zip" "build/$name.dmg" "$stage/"
feed_stage=$(mktemp -d "$PWD/build/feed.XXXXXX")
trap 'rm -rf "$feed_stage"' EXIT
cp "$stage/$name.zip" "$feed_stage/"
cp "$notes" "$feed_stage/$name.md"
Vendor/Sparkle/bin/generate_appcast --account "$account" --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "https://github.com/tdickey-stack/ProCue/releases/download/v$version/" \
    --link "https://github.com/tdickey-stack/ProCue/releases/tag/v$version" "$feed_stage"
cp "$feed_stage/appcast.xml" "$stage/appcast.xml"
CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache" swift Scripts/verify-update.swift "$stage/appcast.xml"
pushd "$stage" >/dev/null
shasum -a 256 "$name.dmg" "$name.zip" appcast.xml > SHA256SUMS
popd >/dev/null
echo "Signed release ready: $stage"
