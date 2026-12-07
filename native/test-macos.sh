#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
developer_dir=$(xcode-select -p)
if [[ -d "$developer_dir/Library/Developer/Frameworks/Testing.framework" ]]; then
    # The standalone Command Line Tools install Swift Testing outside the SDK.
    frameworks="$developer_dir/Library/Developer/Frameworks"
    plugins="$developer_dir/usr/lib/swift/host/plugins/testing"
    export DYLD_FRAMEWORK_PATH="$frameworks${DYLD_FRAMEWORK_PATH:+:$DYLD_FRAMEWORK_PATH}"
    exec swift test --disable-sandbox --disable-xctest -Xswiftc "-F$frameworks" \
        -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xswiftc -plugin-path -Xswiftc "$plugins" -Xlinker "-F$frameworks" \
        -Xlinker -rpath -Xlinker "$frameworks" "$@"
fi
exec swift test --disable-xctest "$@"
