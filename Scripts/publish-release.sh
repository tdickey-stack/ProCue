#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
tag="v$version"
stage="$PWD/build/releases/$version"
repo=tdickey-stack/ProCue
name="ProCue-$version-macOS-Universal"
test -z "$(git status --porcelain)" || { echo "Commit source changes before publishing." >&2; exit 1; }
test -f "$stage/appcast.xml" || { echo "Run Scripts/prepare-release.sh first." >&2; exit 1; }
(cd "$stage" && shasum -a 256 -c SHA256SUMS)
CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache" swift Scripts/verify-update.swift "$stage/appcast.xml"
git fetch origin main
test "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" || { echo "Push this exact source revision to main first." >&2; exit 1; }
# A draft keeps incomplete asset uploads out of the stable update feed.
gh release create "$tag" --repo "$repo" --target "$(git rev-parse HEAD)" --draft \
    --title "ProCue $version — macOS test build" --notes-file "Docs/Releases/$version.md" \
    "$stage/$name.dmg" "$stage/$name.zip" "$stage/appcast.xml" "$stage/SHA256SUMS"
gh release edit "$tag" --repo "$repo" --draft=false --latest
echo "Published https://github.com/$repo/releases/tag/$tag"
