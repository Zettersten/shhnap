#!/usr/bin/env bash
# Packages a built Shnapp.app into a compressed read-only DMG with an Applications shortcut.
# Usage: package-dmg.sh [path/to/Shnapp.app] [output-directory]
set -euo pipefail

mac_dir="$(cd "$(dirname "$0")/.." && pwd)"
app="${1:-$mac_dir/build/Shnapp.app}"
out_dir="${2:-$mac_dir/build}"

test -d "$app"
mkdir -p "$out_dir"

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Unexpected CFBundleShortVersionString: $version" >&2
  exit 1
fi

name="Shnapp-macos-$version-arm64"
dmg="$out_dir/$name.dmg"
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT

cp -R "$app" "$staging/Shnapp.app"
ln -s /Applications "$staging/Applications"

rm -f "$dmg" "$dmg.sha256"
hdiutil create -volname "Shnapp $version" -srcfolder "$staging" -ov \
  -format UDZO -imagekey zlib-level=9 "$dmg" >/dev/null
hdiutil verify "$dmg" >/dev/null

(cd "$out_dir" && shasum -a 256 "$name.dmg" > "$name.dmg.sha256")
echo "$dmg"
