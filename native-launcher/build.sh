#!/bin/zsh
# Build PoE2一鍵繁中啟動器.app into the tool folder (parent of native-launcher/).
set -euo pipefail

script_dir=${0:A:h}
tool_root=${script_dir:h}
app_name='PoE2一鍵繁中啟動器.app'
app_path="$tool_root/$app_name"
macos_dir="$app_path/Contents/MacOS"
sdk=$(/usr/bin/xcrun --show-sdk-path)
target='arm64-apple-macos13.5'

print -- "Building native launcher → $app_path"
/bin/rm -rf -- "$app_path"
/bin/mkdir -p -- "$macos_dir" "$app_path/Contents/Resources"

/usr/bin/swiftc \
  "$script_dir/PoE2Launcher.swift" \
  "$script_dir/LauncherUpdater.swift" \
  "$script_dir/ChineseInputHelper.swift" \
  "$script_dir/PriceCheckHelper.swift" \
  "$script_dir/GameInstall.swift" \
  "$script_dir/ControllerSupportHelper.swift" \
  -sdk "$sdk" \
  -target "$target" \
  -parse-as-library \
  -O \
  -o "$macos_dir/PoE2Launcher"

/bin/cp -- "$script_dir/Info.plist" "$app_path/Contents/Info.plist"
/usr/bin/plutil -convert binary1 "$app_path/Contents/Info.plist" 2>/dev/null || true

if [[ -f "$tool_root/price-check/names.json" ]]; then
  "$tool_root/price-check/build.sh" "$app_path/Contents/Helpers"
else
  print -- 'Price checker skipped: run runtime/node price-check/build-names.mjs first'
fi

# Ad-hoc sign so Gatekeeper is less noisy for local unsigned builds.
if /usr/bin/codesign --force --deep --sign - "$app_path" 2>/dev/null; then
  print -- 'Ad-hoc codesign OK'
else
  print -- 'codesign skipped (optional)'
fi

print -- "Done: $app_path"
