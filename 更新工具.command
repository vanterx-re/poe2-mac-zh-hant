#!/bin/zsh

# 本 fork（vanterx-re/poe2-mac-zh-hant · english-slot-filter-safe）預設停用自動更新。
# 舊版會從上游 ppp753951555/poe2-mac-zh-hant 的 Releases 下載 ZIP 並就地覆蓋，
# 會清掉本機篩選器安全邏輯與原生啟動器，且無摘要／簽章驗證。
#
# 請改從本 fork 的 Releases 手動下載完整 ZIP：
#   https://github.com/vanterx-re/poe2-mac-zh-hant/releases
# 進階覆寫（僅測試，風險自負）：
#   POE2_ZH_UPDATE_URL='https://github.com/vanterx-re/poe2-mac-zh-hant/releases/latest/download/PoE2-Mac-ZhHant.zip' \
#     POE2_ZH_UPDATE_ALLOW=1 ./更新工具.command

script_dir=${0:A:h}
fork_releases='https://github.com/vanterx-re/poe2-mac-zh-hant/releases'
default_url='https://github.com/vanterx-re/poe2-mac-zh-hant/releases/latest/download/PoE2-Mac-ZhHant.zip'
update_url=${POE2_ZH_UPDATE_URL:-$default_url}

work_dir=''
staged_files=()

cleanup() {
  local f
  for f in "${staged_files[@]}"; do
    [[ -n "$f" ]] && /bin/rm -f -- "$f"
  done
  if [[ -n "$work_dir" && "$work_dir" == "$script_dir"/.poe2-update.* ]]; then
    /bin/rm -rf -- "$work_dir"
  fi
}

trap cleanup EXIT
trap 'exit 130' INT TERM HUP

# 解除本工具會被執行的檔案的下載隔離標記（明確路徑、非遞迴、失敗一律略過）。
clear_quarantine() {
  local f
  for f in \
    "$script_dir/繁中遊玩.command" \
    "$script_dir/還原並啟動.command" \
    "$script_dir/啟動器.command" \
    "$script_dir/更新工具.command" \
    "$script_dir/runtime/node" \
    "$script_dir/lib/ggpk-fileops"; do
    [[ -f "$f" ]] && /usr/bin/xattr -d com.apple.quarantine "$f" >/dev/null 2>&1
  done
  return 0
}

bad_download() {
  print -u2 -- '下載到的檔案不完整或格式不符，未做任何變更。'
  print -u2 -- "原因：$1"
  return 1
}

main() {
  if [[ $OSTYPE != darwin* ||
        ( $CPUTYPE != arm64 && $(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null) != 1 ) ]]; then
    print -u2 -- '此工具適用於搭載 Apple Silicon（M 系列晶片）的 Mac。'
    return 1
  fi

  # 防呆：只准在工具資料夾內執行，免得單獨搬到別處時把整包寫進去、覆蓋無關檔案。
  if [[ ! -f "$script_dir/apply.mjs" || -L "$script_dir/apply.mjs" ]]; then
    print -u2 -- '這個資料夾看起來不是工具資料夾（找不到 apply.mjs）。請把「更新工具.command」放回工具資料夾再執行，或重新下載完整 ZIP。未做任何變更。'
    return 1
  fi

  clear_quarantine

  # 預設停用：避免誤連上游或未經驗證的 ZIP 覆蓋本 fork 邏輯。
  if [[ "${POE2_ZH_UPDATE_ALLOW:-}" != 1 ]]; then
    print -u2 -- '已停用自動更新（english-slot-filter-safe fork）。'
    print -u2 -- "請至本 fork Releases 手動下載完整 ZIP：$fork_releases"
    print -u2 -- '請勿使用上游 ppp753951555/poe2-mac-zh-hant 的正式版覆蓋本資料夾。'
    print -u2 -- '若你了解風險且確定下載來源為本 fork，可設 POE2_ZH_UPDATE_ALLOW=1 後再執行。'
    return 1
  fi

  # 阻擋預設／明顯指向上游的 URL，除非呼叫端明確覆寫為其他位址且允許。
  if [[ "$update_url" == *'ppp753951555/poe2-mac-zh-hant'* ]]; then
    print -u2 -- '拒絕從上游 Releases 更新：會蓋掉本 fork 的篩選器安全邏輯。'
    print -u2 -- "請改用：$fork_releases"
    return 1
  fi

  local ps_out
  ps_out=$(LC_ALL=en_US.UTF-8 /bin/ps -axo command= 2>/dev/null)
  if [[ "$ps_out" == *"$script_dir/apply.mjs"* ]]; then
    print -- '偵測到本資料夾的工具正在執行。請等它跑完（或關閉後）再執行更新工具。未做任何變更。'
    return 1
  fi

  work_dir=$(/usr/bin/mktemp -d "$script_dir/.poe2-update.XXXXXX") || {
    print -u2 -- '無法在本資料夾建立暫存目錄（資料夾唯讀或空間不足？），未做任何變更。'
    return 1
  }

  local zip_file="$work_dir/download.zip"
  local extract_dir="$work_dir/extract"
  /bin/mkdir -p "$extract_dir" || { print -u2 -- '無法建立暫存目錄，未做任何變更。'; return 1; }

  print -- '正在從 GitHub 下載（已設 POE2_ZH_UPDATE_ALLOW=1）…'
  print -- "URL: $update_url"
  local -a curl_opts
  curl_opts=(--fail --location --silent --show-error --proto '=https,file' --proto-redir '=https,file')
  if ! /usr/bin/curl "${curl_opts[@]}" --output "$zip_file" -- "$update_url"; then
    print -u2 -- '下載失敗。請檢查網路，或改至 Releases 頁手動下載。'
    print -u2 -- "$fork_releases"
    return 1
  fi

  if ! /usr/bin/unzip -q -d "$extract_dir" -- "$zip_file"; then
    bad_download '無法解壓 ZIP'
    return 1
  fi

  # 找出內含 apply.mjs 的根目錄（允許多一層資料夾）。
  local root=''
  if [[ -f "$extract_dir/apply.mjs" ]]; then
    root=$extract_dir
  else
    local d
    for d in "$extract_dir"/*(N/); do
      if [[ -f "$d/apply.mjs" ]]; then
        root=$d
        break
      fi
    done
  fi
  [[ -n "$root" ]] || { bad_download 'ZIP 內找不到 apply.mjs'; return 1; }

  # 基本結構檢查
  [[ -f "$root/runtime/node" || -f "$root/runtime/LICENSE" ]] || { bad_download '缺少 runtime'; return 1; }
  [[ -f "$root/繁中遊玩.command" ]] || { bad_download '缺少 繁中遊玩.command'; return 1; }

  # 若有 node，做語法檢查
  if [[ -x "$root/runtime/node" && -f "$root/apply.mjs" ]]; then
    if ! "$root/runtime/node" --check "$root/apply.mjs" >/dev/null 2>&1; then
      bad_download 'apply.mjs 語法檢查失敗'
      return 1
    fi
  fi

  # 拒絕 symlink 進入覆蓋清單
  local -a rels=()
  local f rel
  while IFS= read -r f; do
    rel=${f#$root/}
    [[ -z "$rel" || "$rel" == "$f" ]] && continue
    if [[ -L "$f" ]]; then
      bad_download "含有符號連結：$rel"
      return 1
    fi
    [[ -f "$f" ]] || continue
    [[ "$rel" == 更新工具.command ]] && continue
    rels+=("$rel")
  done < <(/usr/bin/find "$root" -type f -print)

  [[ -f "$root/更新工具.command" ]] && rels+=(更新工具.command)

  local dest tmp dir
  for rel in "${rels[@]}"; do
    dest="$script_dir/$rel"
    dir=${dest:h}
    /bin/mkdir -p -- "$dir" || {
      print -u2 -- "更新失敗：無法建立資料夾 ${dir#$script_dir/}。請再執行一次更新工具，或重新下載完整 ZIP。"
      return 1
    }
    tmp=$(/usr/bin/mktemp "$dir/.poe2-stage.XXXXXX") || {
      print -u2 -- "更新失敗：$rel（無法建立暫存檔）。請再執行一次更新工具，或重新下載完整 ZIP。"
      return 1
    }
    staged_files+=("$tmp")
    /bin/cp -p -- "$root/$rel" "$tmp" || {
      print -u2 -- "更新失敗：$rel。請再執行一次更新工具，或重新下載完整 ZIP。"
      return 1
    }
    /bin/mv -f -- "$tmp" "$dest" || {
      print -u2 -- "更新失敗：$rel。請再執行一次更新工具，或重新下載完整 ZIP。"
      return 1
    }
    staged_files=("${staged_files:#$tmp}")
  done

  clear_quarantine
  print -- '更新完成。請關閉後重新開啟啟動器或 .command。'
  print -- '提醒：本工具無 SHA-256／簽章驗證；請只從你信任的 fork Releases 下載。'
  return 0
}

main "$@"
exit $?
