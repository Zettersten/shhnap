#!/usr/bin/env bash
# Builds Shnapp.app for Apple Silicon Macs running macOS 26 or later.
# No Developer ID signing or notarization: the bundle is ad-hoc signed only,
# which Apple Silicon needs to run locally.
set -euo pipefail

mac_dir="$(cd "$(dirname "$0")/.." && pwd)"
repo_dir="$(cd "$mac_dir/../.." && pwd)"
build_dir="$mac_dir/build"
bridge_dir="$build_dir/bridge"
app_dir="$build_dir/Shnapp.app"

if [[ ! -f "$mac_dir/Resources/AppIcon.icns" ]]; then
    echo "Missing $mac_dir/Resources/AppIcon.icns. Run scripts/make-icon.sh." >&2
    exit 1
fi

dotnet publish "$repo_dir/src/Shnapp.CoreBridge/Shnapp.CoreBridge.csproj" \
    -c Release -r osx-arm64 -o "$bridge_dir" --nologo

# SwiftPM links with -lShnappCoreBridge, which resolves libShnappCoreBridge.dylib.
cp "$bridge_dir/ShnappCoreBridge.dylib" "$bridge_dir/libShnappCoreBridge.dylib"
install_name_tool -id @rpath/libShnappCoreBridge.dylib "$bridge_dir/libShnappCoreBridge.dylib"
codesign --force --sign - "$bridge_dir/libShnappCoreBridge.dylib"

cd "$mac_dir"
swift build -c release --arch arm64 \
    -Xlinker -L"$bridge_dir" \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks
binary="$(swift build -c release --arch arm64 --show-bin-path)/Shnapp"

rm -rf "$app_dir"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Frameworks" "$app_dir/Contents/Resources"
cp "$binary" "$app_dir/Contents/MacOS/Shnapp"
cp "$bridge_dir/libShnappCoreBridge.dylib" "$app_dir/Contents/Frameworks/"
cp "$mac_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
for resource in "$mac_dir/Resources"/*; do
    [[ "$(basename "$resource")" == "Info.plist" ]] && continue
    cp -R "$resource" "$app_dir/Contents/Resources/"
done
codesign --force --deep --sign - "$app_dir"

echo "Built $app_dir"
