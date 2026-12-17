#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
mkdir -p .build/clt out
if /usr/bin/xcrun --sdk macosx --show-sdk-platform-path >/dev/null 2>&1; then
    swift build -c release -j 2 --disable-sandbox --manifest-cache local
    binary=.build/release/Worklight
else
    echo "Building with Command Line Tools swiftc (SDK platform unavailable to SwiftPM)"
    swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" -O -j 2 -target x86_64-apple-macosx13.0 -emit-module -emit-library -static \
        -module-name WorklightCore -emit-module-path .build/clt/WorklightCore.swiftmodule \
        Sources/WorklightCore/*.swift -o .build/clt/libWorklightCore.a
    swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" -O -j 2 -target x86_64-apple-macosx13.0 -I Sources/LibProc -I .build/clt -L .build/clt -lWorklightCore \
        Sources/Worklight/*.swift -o .build/clt/Worklight
    binary=.build/clt/Worklight
fi
app="$PWD/out/Worklight.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
mkdir -p "$app/Contents/Resources/ProviderIcons"
cp "$binary" "$app/Contents/MacOS/Worklight"
cp "$binary" "$app/Contents/Helpers/worklight-hook"
codesign --force --sign - "$app/Contents/Helpers/worklight-hook"
cp scripts/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string AppIcon' "$app/Contents/Info.plist"
cp Resources/AppIcon/AppIcon.icns "$app/Contents/Resources/"
cp Resources/ProviderIcons/* "$app/Contents/Resources/ProviderIcons/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
touch "$app"
echo "open \"$app\""
