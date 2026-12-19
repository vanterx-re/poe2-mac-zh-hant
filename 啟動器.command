#!/bin/zsh

# 開啟原生 Mac 視窗啟動器（PoE2一鍵繁中啟動器.app）。
# 不開瀏覽器、不跑本機 HTTP 服務。

script_dir=${0:A:h}
app_path="$script_dir/PoE2一鍵繁中啟動器.app"
node_path="$script_dir/runtime/node"

if [[ $OSTYPE != darwin* ||
      ( $CPUTYPE != arm64 && $(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null) != 1 ) ]]; then
  print -u2 -- '此工具適用於搭載 Apple Silicon（M 系列晶片）的 Mac。'
  exit 1
fi

if [[ ! -d "$app_path" || ! -x "$app_path/Contents/MacOS/PoE2Launcher" ]]; then
  print -u2 -- '找不到原生啟動器 App。請確認資料夾內有「PoE2一鍵繁中啟動器.app」，或執行 native-launcher/build.sh 重新建置。'
  exit 1
fi

if [[ ! -f "$node_path" || ! -x "$node_path" || ! -f "$script_dir/apply.mjs" ]]; then
  print -u2 -- '缺少程式檔案或執行權限。請重新解壓縮整個壓縮檔，再從資料夾內開啟此檔。'
  exit 1
fi

# 使用者已核准開啟本檔，一併解除同一包內附程式的下載隔離標記，
# 免得它們各自再被 macOS 擋一次。只處理下列明確檔案、不遞迴；失敗一律略過。
for quarantined_file in \
  "$script_dir/啟動器.command" \
  "$script_dir/繁中遊玩.command" \
  "$script_dir/還原並啟動.command" \
  "$script_dir/更新工具.command" \
  "$script_dir/runtime/node" \
  "$script_dir/lib/ggpk-fileops" \
  "$app_path"; do
  if [[ -e "$quarantined_file" ]]; then
    /usr/bin/xattr -dr com.apple.quarantine "$quarantined_file" >/dev/null 2>&1
  fi
done

print -- '正在開啟 PoE2 一鍵繁中啟動器（原生視窗）…'
/usr/bin/open "$app_path"
exit $?
