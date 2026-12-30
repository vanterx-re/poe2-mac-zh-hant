#!/bin/zsh
# Build a distributable PoE2-Mac-ZhHant.zip (includes runtime/node + ggpk-fileops).
# Usage: ./scripts/pack-release.sh [output-dir]
set -euo pipefail

script_dir=${0:A:h}
tool_root=${script_dir:h}
out_dir=${1:-$tool_root/dist}
folder_name='PoE2-一鍵繁中'
stage="$out_dir/.stage-$folder_name"
zip_path="$out_dir/PoE2-Mac-ZhHant.zip"

if [[ -x "$tool_root/scripts/build-controller-runtime.sh" ]] && [[ -f "$tool_root/controller-runtime/Makefile" ]]; then
  "$tool_root/scripts/build-controller-runtime.sh"
fi

need=(
  apply.mjs
  native-launcher/LauncherUpdater.swift
  lib/effects.mjs
  lib/custom-effects.mjs
  lib/additional-effects.mjs
  lib/fonts.mjs
  lib/steam.mjs
  runtime/node
  lib/ggpk-fileops
  lib/diagnose.mjs
  'PoE2一鍵繁中啟動器.app/Contents/MacOS/PoE2Launcher'
  'PoE2一鍵繁中啟動器.app/Contents/Helpers/PoE2 查價.app/Contents/MacOS/PoE2PriceCheck'
)

print -- "Packing release from $tool_root"

for rel in $need; do
  if [[ ! -e "$tool_root/$rel" ]]; then
    print -u2 -- "缺少：$rel"
    if [[ "$rel" == runtime/node || "$rel" == lib/ggpk-fileops ]]; then
      print -u2 -- '請先備妥執行檔（勿只用 GitHub Source ZIP）。'
    fi
    if [[ "$rel" == *PoE2Launcher ]]; then
      print -u2 -- '請先執行：./native-launcher/build.sh'
    fi
    exit 1
  fi
done

/bin/mkdir -p -- "$out_dir"
/bin/rm -rf -- "$stage" "$zip_path"
/bin/mkdir -p -- "$stage/$folder_name"

# Copy tree except VCS, dist staging, and local junk.
/usr/bin/rsync -a \
  --exclude '.git' \
  --exclude '.DS_Store' \
  --exclude 'dist/' \
  --exclude '/.poe2-update.*' \
  --exclude '*.ggpk' \
  --exclude '*.ggpk.*' \
  --exclude '.poe2-zh-Hant-steam/' \
  --exclude '_.index*.bin' \
  --exclude '*.bundle.bin' \
  --exclude '*.zip' \
  --exclude 'poe2_production_Config.ini' \
  "$tool_root/" "$stage/$folder_name/"

# Ensure executable bits for distribution.
cd "$stage/$folder_name"
/bin/chmod u+x -- \
  native-launcher/build.sh \
  scripts/pack-release.sh \
  runtime/node \
  lib/ggpk-fileops \
  'PoE2一鍵繁中啟動器.app/Contents/MacOS/PoE2Launcher' 2>/dev/null || true

# Re-sign ad-hoc so the copied .app stays coherent.
if [[ -d 'PoE2一鍵繁中啟動器.app' ]]; then
  /usr/bin/codesign --force --deep --sign - 'PoE2一鍵繁中啟動器.app' 2>/dev/null || true
fi

# Strip quarantine from the staged tree so the zip is cleaner for first open.
/usr/bin/xattr -cr -- "$stage/$folder_name" 2>/dev/null || true

cd "$stage"
/usr/bin/zip -r -y -X "$zip_path" "$folder_name"
/bin/rm -rf -- "$stage"

print -- "Wrote $zip_path"
/bin/ls -lh -- "$zip_path"
print -- "SHA256: $(/usr/bin/shasum -a 256 -- "$zip_path" | /usr/bin/awk '{print $1}')"
