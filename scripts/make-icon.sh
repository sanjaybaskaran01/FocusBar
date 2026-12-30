#!/bin/bash
# Builds Resources/AppIcon.icns from Resources/AppIcon-1024.png (Ember on a Sunrise tile).
set -euo pipefail
cd "$(dirname "$0")/.."
iconset="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z $size $size Resources/AppIcon-1024.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Resources/AppIcon-1024.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o Resources/AppIcon.icns
echo "Built Resources/AppIcon.icns"
