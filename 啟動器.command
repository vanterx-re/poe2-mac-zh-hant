#!/bin/zsh

# 開啟原生 Mac 視窗啟動器（PoE2一鍵繁中啟動器.app）。
# 不開瀏覽器、不跑本機 HTTP 服務。

script_dir=${0:A:h}
app_path="$script_dir/PoE2一鍵繁中啟動器.app"
node_path="$script_dir/runtime/node"
helper_path="$script_dir/lib/ggpk-fileops"
support_dir="${HOME}/Library/Application Support/PoE2ZhHantLauncher"

if [[ $OSTYPE != darwin* ||
      ( $CPUTYPE != arm64 && $(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null) != 1 ) ]]; then
  print -u2 -- '此工具適用於搭載 Apple Silicon（M 系列晶片）的 Mac。'
  exit 1
fi

if [[ ! -d "$app_path" || ! -f "$app_path/Contents/MacOS/PoE2Launcher" ]]; then
  print -u2 -- '找不到原生啟動器 App。請確認資料夾內有「PoE2一鍵繁中啟動器.app」，或執行 native-launcher/build.sh 重新建置。'
  exit 1
fi

# 從網路解壓後偶發失去 +x；先補執行權限再檢查。
/bin/chmod u+x -- \
  "$script_dir/啟動器.command" \
  "$script_dir/繁中遊玩.command" \
  "$script_dir/還原並啟動.command" \
  "$script_dir/更新工具.command" \
  "$app_path/Contents/MacOS/PoE2Launcher" \
  "$node_path" \
  "$helper_path" 2>/dev/null || true

if [[ ! -f "$node_path" || ! -x "$node_path" || ! -f "$script_dir/apply.mjs" ]]; then
  print -u2 -- '缺少程式檔案或執行權限。請改下載 Releases 的完整 ZIP（含 runtime/node），重新解壓縮後再從此資料夾開啟。'
  exit 1
fi

# 記住工具根目錄，避免直接開 .app 時被 App Translocation 找不到旁邊的檔案。
/bin/mkdir -p -- "$support_dir"
print -r -- "$script_dir" >|"$support_dir/tool-root.txt"

# 使用者已核准開啟本檔，一併解除同一包內附程式的下載隔離標記，
# 免得它們各自再被 macOS 擋一次／觸發 App Translocation。只處理下列明確路徑；失敗一律略過。
for quarantined_file in \
  "$script_dir/啟動器.command" \
  "$script_dir/繁中遊玩.command" \
  "$script_dir/還原並啟動.command" \
  "$script_dir/更新工具.command" \
  "$node_path" \
  "$helper_path" \
  "$app_path"; do
  if [[ -e "$quarantined_file" ]]; then
    /usr/bin/xattr -dr com.apple.quarantine "$quarantined_file" >/dev/null 2>&1
  fi
done

print -- '正在開啟 PoE2 一鍵繁中啟動器（原生視窗）…'
/usr/bin/open "$app_path"
exit $?
