#!/usr/bin/env bash
# Renders shnapp.rb from the template for one macOS release.
# Usage: render-cask.sh <version> <dmg.sha256-file-or-hex> <output.rb>
set -euo pipefail

version="${1:?Pass the release version, for example 2.1.0.}"
checksum_input="${2:?Pass the DMG checksum file or its SHA-256 value.}"
output="${3:?Pass the output path.}"

if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "Invalid version: $version" >&2
  exit 1
fi

if [[ -f "$checksum_input" ]]; then
  sha256="$(cut -d' ' -f1 < "$checksum_input")"
else
  sha256="$checksum_input"
fi
if [[ ! "$sha256" =~ ^[a-f0-9]{64}$ ]]; then
  echo "Invalid SHA-256: $sha256" >&2
  exit 1
fi

template="$(cd "$(dirname "$0")" && pwd)/shnapp.rb.in"
mkdir -p "$(dirname "$output")"
sed -e "s/__VERSION__/$version/g" -e "s/__SHA256__/$sha256/g" "$template" > "$output"
echo "$output"
