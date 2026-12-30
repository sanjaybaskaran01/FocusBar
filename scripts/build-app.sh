#!/bin/bash
# Builds a release FocusBar.app in the project root and signs it ad hoc.
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_dir"

swift build -c release
binary_dir="$(swift build -c release --show-bin-path)"

app_path="$project_dir/FocusBar.app"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
# Copy then rename so a running copy of the app is never left with a half-written binary.
cp "$binary_dir/FocusBar" "$app_path/Contents/MacOS/FocusBar.new"
mv -f "$app_path/Contents/MacOS/FocusBar.new" "$app_path/Contents/MacOS/FocusBar"
cp "$project_dir/Info.plist" "$app_path/Contents/Info.plist"
cp "$project_dir/Resources/AppIcon.icns" "$app_path/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app_path"
echo "Built $app_path"
