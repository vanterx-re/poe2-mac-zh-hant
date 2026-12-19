#!/bin/zsh

script_dir=${0:A:h}
node_path="$script_dir/runtime/node"
helper_path="$script_dir/lib/ggpk-fileops"
entry_point="$script_dir/apply.mjs"
support_dir="${HOME}/Library/Application Support/PoE2ZhHantLauncher"

if [[ $OSTYPE != darwin* ||
      ( $CPUTYPE != arm64 && $(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null) != 1 ) ]]; then
  print -u2 -- '此工具適用於搭載 Apple Silicon（M 系列晶片）的 Mac。'
  exit 1
fi

/bin/chmod u+x -- \
  "$script_dir/繁中遊玩.command" \
  "$script_dir/還原並啟動.command" \
  "$script_dir/啟動器.command" \
  "$script_dir/更新工具.command" \
  "$node_path" \
  "$helper_path" 2>/dev/null || true

if [[ ! -f "$node_path" || ! -x "$node_path" || ! -f "$entry_point" || ! -r "$entry_point" ]]; then
  print -u2 -- '缺少程式檔案或執行權限。請改下載 Releases 的完整 ZIP（含 runtime/node），重新解壓縮後再從資料夾內開啟此檔。'
  exit 1
fi

/bin/mkdir -p -- "$support_dir"
print -r -- "$script_dir" >|"$support_dir/tool-root.txt"

# 使用者已核准開啟本檔，一併解除同一包內附程式的下載隔離標記，
# 免得它們各自再被 macOS 擋一次。只處理下列明確檔案、不遞迴；失敗一律略過。
for quarantined_file in \
  "$script_dir/繁中遊玩.command" \
  "$script_dir/還原並啟動.command" \
  "$script_dir/更新工具.command" \
  "$node_path" \
  "$helper_path"; do
  [[ -e "$quarantined_file" ]] && /usr/bin/xattr -dr com.apple.quarantine "$quarantined_file" >/dev/null 2>&1
done

exec "$node_path" "$entry_point" --restore "$@"
