#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bundle="$PWD/build/ProCue Timeline Preview.app"
PROCUE_BUNDLE_PATH="$bundle" Scripts/build-app.sh
plist="$bundle/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set CFBundleIdentifier tv.crosspointe.ProCue.TimelinePreview' "$plist"
/usr/libexec/PlistBuddy -c 'Set CFBundleName ProCue Timeline Preview' "$plist"
/usr/libexec/PlistBuddy -c 'Set CFBundleDisplayName ProCue Timeline Preview' "$plist"
/usr/libexec/PlistBuddy -c 'Set CFBundleShortVersionString 0.7.8-timeline.1' "$plist"
/usr/libexec/PlistBuddy -c 'Add ProCueLocalPreview bool true' "$plist"
codesign --force --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
echo "Local preview only: $bundle"
