#!/bin/zsh
# 唯讀檢查 PoE 2 的 Content.ggpk 與備份。

script_dir=${0:A:h}
launcher=false
if [[ "$1" == "--launcher" ]]; then
  launcher=true
  shift
fi

tool_root="$script_dir"
if [[ "$launcher" == true && -n "$POE2_DIAGNOSTIC_TOOL_ROOT" ]]; then
  tool_root="$POE2_DIAGNOSTIC_TOOL_ROOT"
elif [[ ! -x "$tool_root/runtime/node" ]]; then
  saved="$HOME/Library/Application Support/PoE2ZhHantLauncher/tool-root.txt"
  if [[ -r "$saved" ]]; then
    tool_root=$(<"$saved")
  fi
  if [[ ! -x "$tool_root/runtime/node" && "$launcher" == false ]]; then
    tool_root=$(/usr/bin/osascript -e 'activate' -e 'POSIX path of (choose folder with prompt "請選擇中文化工具資料夾（裡面有 apply.mjs 和 runtime）")' 2>/dev/null) || exit 1
  fi
fi

if [[ ! -x "$tool_root/runtime/node" ]]; then
  print -- "找不到中文化工具的 runtime/node。請把這個檢查檔放進完整的中文化工具資料夾。"
  exit 1
fi

# Steam 版（散裝 Bundles2）交給 apply.mjs 做唯讀檢查。
is_steam_dir() {
  [[ -d "$1" && ! -e "$1/Content.ggpk" && ! -e "$1/Path of Exile 2.app" ]] || return 1
  [[ -e "$1/PathOfExileClient.app" || -e "$1/Bundles2/_.index.bin" ]] && return 0
  local manifest="${1:A:h:h}/appmanifest_2694490.acf"
  [[ -f "$manifest" ]] && /usr/bin/grep -qF "\"${1:t}\"" "$manifest"
}

run_check() {
  if [[ -n "$1" ]] && is_steam_dir "$1"; then
    if [[ ! -f "$tool_root/lib/steam.mjs" ]]; then
      print -- "這是 Steam 版的遊戲資料夾。目前的工具版本只能檢查官網版的 Content.ggpk。"
      return 1
    fi
    "$tool_root/runtime/node" "$tool_root/apply.mjs" --diagnose --edition steam --game-dir "$1" 2>&1
    return $?
  fi
  "$tool_root/runtime/node" --input-type=module - "$@" <<'JS'
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';

const problems = [];
let checked = 0;

function inspect(file) {
  const fd = fs.openSync(file, fs.constants.O_RDONLY | fs.constants.O_NONBLOCK);
  try {
    const stat = fs.fstatSync(fd);
    if (!stat.isFile()) throw new Error('這不是一般檔案');

    function read(length, offset) {
      if (!Number.isSafeInteger(length) || !Number.isSafeInteger(offset) ||
          length < 0 || offset < 0 || offset + length > stat.size) {
        throw new Error('檔案內容超出範圍');
      }
      if (length > 64 * 1024 * 1024) throw new Error('目錄資料異常過大');
      const data = Buffer.alloc(length);
      let done = 0;
      while (done < length) {
        const count = fs.readSync(fd, data, done, length - done, offset + done);
        if (count === 0) throw new Error('無法完整讀取檔案');
        done += count;
      }
      return data;
    }

    function record(offset) {
      const header = read(16, offset);
      const kind = header.toString('ascii', 4, 8);
      const nameLength = header.readUInt32LE(8);
      if (!['PDIR', 'FILE'].includes(kind) || nameLength < 1 || nameLength > 1000) {
        throw new Error(`無效的 GGPK 資料（位置 ${offset}）`);
      }
      const digestOffset = kind === 'PDIR' ? 16 : 12;
      const nameStart = offset + (kind === 'PDIR' ? 48 : 44);
      const nameBytes = read(nameLength * 4, nameStart);
      const chars = [];
      for (let i = 0; i < nameLength; i++) {
        const code = nameBytes.readUInt32LE(i * 4);
        if (code === 0) break;
        chars.push(String.fromCodePoint(code));
      }
      const dataOffset = nameStart + nameBytes.length;
      const end = offset + header.readUInt32LE(0);
      const count = kind === 'PDIR' ? header.readUInt32LE(12) : 0;
      if (end < dataOffset || end > stat.size || count * 12 > end - dataOffset) {
        throw new Error(`無效的 GGPK 資料大小（${chars.join('') || '(root)'}）`);
      }
      return {
        kind, name: chars.join(''), count, dataOffset,
        digest: read(32, offset + digestOffset),
      };
    }

    const header = read(28, 0);
    if (header.toString('ascii', 4, 8) !== 'GGPK' || header.readUInt32LE(8) !== 4) {
      throw new Error('無法辨識的 GGPK 格式');
    }
    const root = record(Number(header.readBigUInt64LE(12)));
    if (root.kind !== 'PDIR') throw new Error('找不到 GGPK 根目錄');

    const errors = [];
    function verify(directory, label) {
      const entries = read(directory.count * 12, directory.dataOffset);
      const hash = createHash('sha256');
      const children = [];
      for (let i = 0; i < directory.count; i++) {
        const child = record(Number(entries.readBigUInt64LE(i * 12 + 4)));
        hash.update(child.digest);
        children.push(child);
      }
      if (!hash.digest().equals(directory.digest)) {
        errors.push(`${label}校驗不符`);
      }
      return children;
    }

    const children = verify(root, '根目錄');
    const bundles = children.find(child => child.name.toLowerCase() === 'bundles2');
    if (!bundles || bundles.kind !== 'PDIR') {
      errors.push('找不到 Bundles2 目錄');
    } else {
      verify(bundles, 'Bundles2 目錄');
    }
    return errors;
  } finally {
    fs.closeSync(fd);
  }
}

try {
  const requested = process.argv[2] || path.join(os.homedir(), 'Library/Application Support/Path of Exile 2');
  console.log('PoE 2 遊戲檔案檢查（唯讀，不會修改遊戲檔案）');
  console.log(`檢查位置：${requested}`);
  let directory;
  try {
    directory = fs.realpathSync(requested);
  } catch (error) {
    throw new Error(`無法開啟遊戲資料夾，請確認外接硬碟已接上。${error.message}`);
  }
  console.log(`實際遊戲目錄：${directory}`);

  const names = fs.readdirSync(directory)
    .filter(name => name.startsWith('Content.ggpk') && !name.endsWith('.json'))
    .sort((a, b) => a === 'Content.ggpk' ? -1 : b === 'Content.ggpk' ? 1 : a.localeCompare(b));

  if (!names.includes('Content.ggpk')) {
    console.log('[有問題] 找不到目前使用的遊戲檔：Content.ggpk');
    problems.push('Content.ggpk');
  }

  for (const name of names) {
    const file = path.join(directory, name);
    let label = '其他檔案';
    if (name === 'Content.ggpk') label = '目前遊戲檔';
    else if (name.startsWith('Content.ggpk.before-zh-Hant-')) {
      label = name.endsWith('.zh-Hant') ? '繁中備份' : '原始備份';
    }
    checked++;
    try {
      const stat = fs.lstatSync(file);
      let linkError = false;
      if (stat.isSymbolicLink()) {
        linkError = true;
        console.log(`[注意] ${name} 是符號連結，指向 ${fs.readlinkSync(file)}。中文化工具不支援單一 GGPK 檔案的符號連結。`);
      }
      const errors = inspect(file);
      if (linkError) errors.push('中文化工具無法直接讀取此檔案連結');
      if (errors.length) {
        console.log(`[有問題] ${label}：${name} — ${errors.join('；')}`);
        problems.push(name);
      } else {
        console.log(`[正常] ${label}：${name}`);
      }
    } catch (error) {
      console.log(`[有問題] ${label}：${name} — 無法檢查：${error.message}`);
      problems.push(name);
    }
  }

  console.log(`檢查完成：共檢查 ${checked} 個檔案，${problems.length} 個有問題。`);
  if (problems.length) {
    for (const name of problems) console.log(`有問題的檔案：${path.join(directory, name)}`);
    console.log('請保留這些檔案與備份，並將檢查結果提供給工具作者。');
    process.exitCode = 2;
  } else {
    console.log('所有檢查的檔案，其根目錄與 Bundles2 目錄校驗皆正常。');
  }
} catch (error) {
  console.log(`檢查失敗：${error.message}`);
  process.exitCode = 1;
}
JS
}

if [[ "$launcher" == true ]]; then
  run_check "$@"
  exit $?
fi

if (( $# == 0 )) && [[ ! -e "$HOME/Library/Application Support/Path of Exile 2" && -f "$tool_root/lib/steam.mjs" ]]; then
  steam_dirs=("${(@f)$("$tool_root/runtime/node" --input-type=module -e \
    'const m = await import(process.argv[1]); console.log(m.findSteamInstalls().join("\n"))' \
    "$tool_root/lib/steam.mjs" 2>/dev/null)}")
  if (( ${#steam_dirs} == 1 )) && [[ -n "${steam_dirs[1]}" ]]; then
    set -- "${steam_dirs[1]}"
  fi
fi

if (( $# == 0 )) && [[ ! -e "$HOME/Library/Application Support/Path of Exile 2" ]]; then
  print -- "找不到預設遊戲資料夾，請選擇外接硬碟上的遊戲資料夾。"
  selected=$(/usr/bin/osascript -e 'activate' -e 'POSIX path of (choose folder with prompt "請選擇含有 Content.ggpk 或 Bundles2 的遊戲資料夾")' 2>/dev/null) || exit 1
  set -- "$selected"
fi

result=$(run_check "$@")
check_status=$?
print -r -- "$result"
if printf '%s\n' "$result" | pbcopy; then
  print -- ""
  print -- "檢查結果已複製到剪貼簿，可直接貼上傳送。"
fi
exit $check_status
