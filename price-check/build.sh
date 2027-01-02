#!/bin/zsh
# Build "PoE2 查價.app". Usage: build.sh <output folder>
# Run build-names.mjs first to create names.json.
set -euo pipefail

script_dir=${0:A:h}
app_path="${1:?output folder}/PoE2 查價.app"

[[ -f "$script_dir/names.json" ]] || { print -u2 -- 'names.json is missing. Run build-names.mjs first.'; exit 1 }

/bin/rm -rf -- "$app_path"
/bin/mkdir -p -- "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
/usr/bin/swiftc "$script_dir/PriceCore.swift" "$script_dir/PriceCheckApp.swift" \
  -sdk "$(/usr/bin/xcrun --show-sdk-path)" -target arm64-apple-macos13.5 \
  -framework GameController \
  -parse-as-library -O -o "$app_path/Contents/MacOS/PoE2PriceCheck"
/bin/cp -- "$script_dir/Info.plist" "$app_path/Contents/Info.plist"
/bin/cp -- "$script_dir/names.json" "$app_path/Contents/Resources/names.json"
/usr/bin/codesign --force --sign - "$app_path"
print -- "Done: $app_path"
