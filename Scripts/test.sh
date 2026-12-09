#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
mkdir -p .build
port_file=$(mktemp "$PWD/.build/mock-port.XXXXXX")
tcp_port_file=$(mktemp "$PWD/.build/mock-tcp-port.XXXXXX")
missing_port_file=$(mktemp "$PWD/.build/mock-missing-port.XXXXXX")
arrangement_port_file=$(mktemp "$PWD/.build/mock-arrangement-port.XXXXXX")
recording_port_file=$(mktemp "$PWD/.build/mock-recording-port.XXXXXX")
follow_port_file=$(mktemp "$PWD/.build/mock-follow-port.XXXXXX")
manual_playlist_port_file=$(mktemp "$PWD/.build/mock-manual-playlist-port.XXXXXX")
python3 Scripts/mock_propresenter.py --port-file "$port_file" --tcp-port-file "$tcp_port_file" --missing-presentation-port-file "$missing_port_file" --arrangement-port-file "$arrangement_port_file" --recording-port-file "$recording_port_file" --follow-port-file "$follow_port_file" --manual-playlist-port-file "$manual_playlist_port_file" &
mock_pid=$!
trap 'kill "$mock_pid" 2>/dev/null || true; rm -f "$port_file" "$tcp_port_file" "$missing_port_file" "$arrangement_port_file" "$recording_port_file" "$follow_port_file" "$manual_playlist_port_file"' EXIT
for attempt in {1..50}; do
    if [ -s "$port_file" ] && [ -s "$tcp_port_file" ] && [ -s "$missing_port_file" ] && [ -s "$arrangement_port_file" ] && [ -s "$recording_port_file" ] && [ -s "$follow_port_file" ] && [ -s "$manual_playlist_port_file" ]; then break; fi
    sleep 0.1
done
if [ ! -s "$port_file" ] || [ ! -s "$tcp_port_file" ] || [ ! -s "$missing_port_file" ] || [ ! -s "$arrangement_port_file" ] || [ ! -s "$recording_port_file" ] || [ ! -s "$follow_port_file" ] || [ ! -s "$manual_playlist_port_file" ]; then echo "Local API fixture did not start." >&2; exit 1; fi
export PROCUE_TEST_PORT
PROCUE_TEST_PORT=$(cat "$port_file")
export PROCUE_TEST_TCP_PORT
PROCUE_TEST_TCP_PORT=$(cat "$tcp_port_file")
export PROCUE_TEST_MISSING_PORT
PROCUE_TEST_MISSING_PORT=$(cat "$missing_port_file")
export PROCUE_TEST_ARRANGEMENT_PORT
PROCUE_TEST_ARRANGEMENT_PORT=$(cat "$arrangement_port_file")
export PROCUE_TEST_RECORDING_PORT
PROCUE_TEST_RECORDING_PORT=$(cat "$recording_port_file")
export PROCUE_TEST_FOLLOW_PORT
PROCUE_TEST_FOLLOW_PORT=$(cat "$follow_port_file")
export PROCUE_TEST_MANUAL_PLAYLIST_PORT
PROCUE_TEST_MANUAL_PLAYLIST_PORT=$(cat "$manual_playlist_port_file")
developer_dir=$(xcode-select -p)
testing_frameworks="$developer_dir/Library/Developer/Frameworks"
testing_flags=()
if [ -d "$testing_frameworks/Testing.framework" ]; then
    # Some Command Line Tools releases omit the optional Foundation overlay module.
    testing_flags=(-Xswiftc -F -Xswiftc "$testing_frameworks" -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xlinker -F -Xlinker "$testing_frameworks" -Xlinker -rpath -Xlinker "$testing_frameworks")
fi
swift test --enable-swift-testing --disable-xctest --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security "${testing_flags[@]}" "$@"
