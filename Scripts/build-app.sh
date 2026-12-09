#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
build_flags=(-c release --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security)
for architecture in arm64 x86_64; do
    swift build "${build_flags[@]}" --arch "$architecture"
done
arm_bin=$(swift build "${build_flags[@]}" --arch arm64 --show-bin-path)
intel_bin=$(swift build "${build_flags[@]}" --arch x86_64 --show-bin-path)
bundle="${PROCUE_BUNDLE_PATH:-$PWD/build/ProCue.app}"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Frameworks" "$bundle/Contents/Resources/Licenses"
lipo -create "$arm_bin/ProCue" "$intel_bin/ProCue" -output "$bundle/Contents/MacOS/ProCue"
lipo -create "$arm_bin/libLTC.dylib" "$intel_bin/libLTC.dylib" -output "$bundle/Contents/Frameworks/libLTC.dylib"
ditto Vendor/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$bundle/Contents/Frameworks/Sparkle.framework"
cp Vendor/Sparkle/LICENSE "$bundle/Contents/Resources/Licenses/Sparkle.txt"
cp Resources/Info.plist "$bundle/Contents/Info.plist"
cp "Docs/Operator Guide.html" "$bundle/Contents/Resources/Operator Guide.html"
cp Vendor/libltc/COPYING "$bundle/Contents/Resources/Licenses/libltc-LGPL-3.0.txt"
cp Vendor/libltc/COPYING.GPL3 "$bundle/Contents/Resources/Licenses/GPL-3.0.txt"
cp Docs/THIRD_PARTY_NOTICES.md "$bundle/Contents/Resources/Licenses/THIRD_PARTY_NOTICES.md"
tar --exclude=.git --exclude=.build --exclude=.swiftpm -czf "$bundle/Contents/Resources/libltc-source.tar.gz" -C Vendor libltc
if [ -f Resources/ProCue.icns ]; then cp Resources/ProCue.icns "$bundle/Contents/Resources/ProCue.icns"; fi
install_name_tool -add_rpath '@executable_path/../Frameworks' "$bundle/Contents/MacOS/ProCue"
codesign --force --sign - "$bundle/Contents/Frameworks/libLTC.dylib"
codesign --force --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
lipo "$bundle/Contents/MacOS/ProCue" -verify_arch arm64 x86_64
lipo "$bundle/Contents/Frameworks/libLTC.dylib" -verify_arch arm64 x86_64
echo "Built $bundle"
