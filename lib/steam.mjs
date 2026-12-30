// Support for the Steam edition of PoE 2, which keeps Bundles2 as loose files.
// Original bundles are never modified. New content goes into one added bundle,
// and only Bundles2/_.index.bin is replaced.
import { execFileSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import {
  closeSync, constants, fstatSync, fsyncSync, linkSync, lstatSync, mkdirSync, openSync,
  readdirSync, readFileSync, readSync, realpathSync, renameSync, rmdirSync, statSync, unlinkSync, writeSync,
} from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, isAbsolute, join } from 'node:path';
import { noteIfUnsupported } from './controller/runtime.mjs';

export const steamAppId = '2694490';
export const steamGameApp = 'PathOfExileClient.app';
export const steamBackupFolder = '.poe2-zh-Hant-steam';
export const steamPatchFolder = 'PoE2ZhHant';
const indexName = '_.index.bin';
const defaultInstallFolder = 'Path of Exile 2';
const steamRoot = () => join(homedir(), 'Library/Application Support/Steam');
const repairHint = '請在 Steam 對 Path of Exile 2 執行「驗證遊戲檔案的完整性」後再試。';
const patchBundleName = new RegExp(`^${steamPatchFolder}/patch-[0-9a-f]{16}$`);
const sha256Pattern = /^[0-9a-f]{64}$/;

const sha256 = data => createHash('sha256').update(data).digest('hex');

function info(path) {
  try {
    return lstatSync(path, { bigint: true });
  } catch (error) {
    if (error.code === 'ENOENT' || error.code === 'ENOTDIR') return undefined;
    throw error;
  }
}

function exists(path) {
  try {
    statSync(path);
    return true;
  } catch {
    return false;
  }
}

// ---------- Steam VDF files ----------

export function parseVdf(text) {
  const tokens = [];
  const pattern = /"((?:[^"\\]|\\.)*)"|([{}])|\/\/[^\n]*/g;
  for (const match of text.matchAll(pattern)) {
    if (match[2]) tokens.push({ brace: match[2] });
    else if (match[1] !== undefined) tokens.push({ text: match[1].replace(/\\(["\\])/g, '$1') });
  }
  let position = 0;
  function object(nested) {
    const result = Object.create(null);
    while (position < tokens.length) {
      const key = tokens[position++];
      if (key.brace === '}') {
        if (nested) return result;
        throw new Error('Unexpected } in Steam file');
      }
      const value = tokens[position++];
      if (key.text === undefined || !value || value.brace === '}') throw new Error('Malformed Steam file');
      result[key.text.toLowerCase()] = value.brace === '{' ? object(true) : value.text;
    }
    if (nested) throw new Error('Truncated Steam file');
    return result;
  }
  return object(false);
}

function steamLibraries() {
  const root = steamRoot();
  const libraries = [root];
  for (const file of [join(root, 'steamapps/libraryfolders.vdf'), join(root, 'config/libraryfolders.vdf')]) {
    try {
      const folders = parseVdf(readFileSync(file, 'utf8')).libraryfolders ?? {};
      for (const [key, entry] of Object.entries(folders)) {
        if (!/^\d+$/.test(key)) continue;
        const path = typeof entry === 'string' ? entry : entry.path;
        if (typeof path === 'string' && isAbsolute(path)) libraries.push(path);
      }
    } catch {
      // A missing or unreadable list leaves the default library.
    }
  }
  return [...new Set(libraries)];
}

function manifestPath(steamapps) {
  return join(steamapps, `appmanifest_${steamAppId}.acf`);
}

function readManifest(file) {
  const state = parseVdf(readFileSync(file, 'utf8')).appstate;
  if (!state || typeof state !== 'object' || state.appid !== steamAppId) {
    throw new Error(`無法辨識 Steam 安裝紀錄 ${file}`);
  }
  const text = key => (typeof state[key] === 'string' ? state[key] : '');
  const folder = text('installdir') || defaultInstallFolder;
  if (folder.includes('/') || folder === '.' || folder === '..') throw new Error(`Steam 安裝目錄名稱無效 ${folder}`);
  return { file, folder, flags: text('stateflags'), buildId: text('buildid'), targetBuildId: text('targetbuildid') };
}

export function findSteamInstalls() {
  const found = new Set();
  for (const library of steamLibraries()) {
    const steamapps = join(library, 'steamapps');
    let folder = defaultInstallFolder;
    let listed = false;
    try {
      folder = readManifest(manifestPath(steamapps)).folder;
      listed = true;
    } catch {
      // Fall back to looking for the files themselves.
    }
    const directory = join(steamapps, 'common', folder);
    if (exists(directory) && (listed || looksLikeSteam(directory))) found.add(realpathSync(directory));
  }
  return [...found];
}

export function looksLikeSteam(directory) {
  return exists(join(directory, steamGameApp)) || exists(join(directory, 'Bundles2', indexName));
}

function findManifest(directory) {
  const candidates = [dirname(dirname(directory)), ...steamLibraries().map(library => join(library, 'steamapps'))];
  for (const steamapps of candidates) {
    const file = manifestPath(steamapps);
    if (!exists(file)) continue;
    let manifest;
    try {
      manifest = readManifest(file);
    } catch (error) {
      throw new Error(`無法讀取 Steam 安裝紀錄，請稍後再試。${error.message}`);
    }
    const listed = join(steamapps, 'common', manifest.folder);
    if (exists(listed) && realpathSync(listed) === directory) return manifest;
  }
  return undefined;
}

// Steam EAppState: 4 = fully installed, 64 = app running (checked separately by process).
function steamProblem(manifest) {
  if (!manifest) {
    return '找不到這個資料夾對應的 Steam 安裝紀錄（appmanifest_2694490.acf）。請選擇 Steam 收藏庫 steamapps/common 裡的 Path of Exile 2 資料夾。';
  }
  const flags = /^\d+$/.test(manifest.flags) ? Number(manifest.flags) : -1;
  const pending = manifest.targetBuildId && manifest.targetBuildId !== '0' && manifest.targetBuildId !== manifest.buildId;
  if (flags < 0 || (flags & ~64) !== 4 || pending) {
    return `Steam 正在下載、更新或驗證 Path of Exile 2，或有尚未完成的更新（狀態 ${manifest.flags || '未知'}）。請等 Steam 完成後再試。`;
  }
  return undefined;
}

function requireSteamIdle(directory) {
  const manifest = findManifest(directory);
  const problem = steamProblem(manifest);
  if (problem) throw new Error(problem);
  return manifest;
}

// ---------- File helpers ----------

function requireRegular(path, label) {
  const stat = info(path);
  if (!stat) throw new Error(`找不到${label}：${path}`);
  if (!stat.isFile()) throw new Error(`${label}不是一般檔案（不支援符號連結）：${path}`);
  return stat;
}

function requireFolder(path, label) {
  const stat = info(path);
  if (!stat) throw new Error(`找不到${label}：${path}`);
  if (!stat.isDirectory()) throw new Error(`${label}不是一般資料夾（不支援符號連結）：${path}`);
  return stat;
}

function ensureFolder(path, label) {
  if (!info(path)) mkdirSync(path, { mode: 0o755 });
  requireFolder(path, label);
}

function readRegular(path, label = '檔案') {
  const handle = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    if (!fstatSync(handle).isFile()) throw new Error(`${label}不是一般檔案：${path}`);
    return readFileSync(handle);
  } finally {
    closeSync(handle);
  }
}

function writeNew(path, data, mode = 0o644) {
  const handle = openSync(path, constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL | constants.O_NOFOLLOW, mode);
  try {
    let done = 0;
    while (done < data.length) {
      const count = writeSync(handle, data, done, data.length - done);
      if (count <= 0) throw new Error(`無法寫入 ${path}`);
      done += count;
    }
    fsyncSync(handle);
  } catch (error) {
    closeSync(handle);
    removeQuietly(path);
    throw error;
  }
  closeSync(handle);
}

function temporaryBeside(path) {
  return join(dirname(path), `.poe2-steam-tmp-${randomBytes(6).toString('hex')}`);
}

function writeAtomic(path, data, mode = 0o644) {
  const temporary = temporaryBeside(path);
  writeNew(temporary, data, mode);
  try {
    renameSync(temporary, path);
  } catch (error) {
    removeQuietly(temporary);
    throw error;
  }
}

function removeQuietly(path) {
  try {
    unlinkSync(path);
  } catch (error) {
    if (error.code !== 'ENOENT') console.warn(`無法刪除 ${path}：${error.message}`);
  }
}

function sameFile(a, b) {
  return Boolean(a && b) && a.dev === b.dev && a.ino === b.ino && a.size === b.size && a.mtimeNs === b.mtimeNs;
}

function fileDigest(path) {
  try {
    return sha256(readRegular(path));
  } catch {
    return undefined;
  }
}

// ---------- Loose bundle storage ----------

function bundleFile(bundles, name) {
  const parts = name.split('/');
  if (!name || name.includes('\\') || name.includes('\0') || parts.some(part => !part || part === '.' || part === '..')) {
    throw new Error(`索引中的資源包名稱無效：${name}`);
  }
  return join(bundles, ...parts) + '.bundle.bin';
}

// Presents loose files through the same record interface as the GGPK reader.
// Each file gets its own range of a virtual address space.
export function openLooseStorage(source, codec) {
  const ranges = [];
  const opened = new Map();
  let next = 0;
  const folder = { kind: 'PDIR', name: 'Bundles2', offset: -1 };

  function add(name, path) {
    const known = opened.get(path);
    if (known) return known;
    requireRegular(path, '遊戲資源檔');
    const handle = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW);
    const stat = fstatSync(handle, { bigint: true });
    const record = { kind: 'FILE', name, path, handle, loose: true, offset: next, dataOffset: next, dataLength: Number(stat.size), stat };
    ranges.push(record);
    opened.set(path, record);
    next += record.dataLength + 4096;
    return record;
  }

  let last;
  function read(length, offset) {
    let record = last;
    if (!record || offset < record.dataOffset || offset >= record.dataOffset + record.dataLength) {
      record = ranges.find(item => offset >= item.dataOffset && offset < item.dataOffset + item.dataLength);
      last = record;
    }
    if (!record || !Number.isSafeInteger(length) || length < 0 || offset + length > record.dataOffset + record.dataLength) {
      throw new Error(`讀取超出資源檔範圍 ${record?.path ?? offset}`);
    }
    const data = Buffer.allocUnsafe(length);
    let done = 0;
    while (done < length) {
      const count = readSync(record.handle, data, done, length - done, offset - record.dataOffset + done);
      if (count === 0) throw new Error(`無法完整讀取 ${record.path}`);
      done += count;
    }
    return data;
  }

  function close() {
    for (const record of ranges) closeSync(record.handle);
    ranges.length = 0;
  }

  function digest(record) {
    record.digest ??= createHash('sha256').update(read(record.dataLength, record.dataOffset)).digest();
    return record.digest;
  }

  function checkHeader(record) {
    if (record.checked) return;
    if (record.dataLength < 60) throw new Error(`資源檔不完整：${record.path}。${repairHint}`);
    const header = read(60, record.dataOffset);
    if (12 + header.readUInt32LE(8) + header.readUInt32LE(4) !== record.dataLength) {
      throw new Error(`資源檔大小不符：${record.path}。${repairHint}`);
    }
    record.checked = true;
  }

  let indexRecord;
  try {
    indexRecord = add(indexName, source.index);
    checkHeader(indexRecord);
  } catch (error) {
    close();
    throw error;
  }

  return {
    revision: indexRecord.stat,
    read,
    digest,
    checkHeader,
    close,
    loadIndex() {
      const raw = codec.decode((length, offset) => read(length, indexRecord.dataOffset + offset));
      return { root: folder, bundleFolder: folder, indexRecord, raw, loose: this, ...codec.parse(raw) };
    },
    lookup(index, number) {
      const bundle = index.bundles[number];
      if (!bundle) throw new Error(`Invalid index bundle number ${number}`);
      const path = source.overrides?.get(bundle.name) ?? bundleFile(source.bundles, bundle.name);
      if (!info(path)) throw new Error(`找不到遊戲資源檔 ${path}。${repairHint}`);
      return { bundle, parents: [], record: add(basename(path), path) };
    },
    build(index, changes) {
      return buildPatch(index, changes, read, codec);
    },
  };
}

function encodeBundle(template, oodle, parts, codec) {
  const chunkSize = template.readUInt32LE(40);
  const data = parts.length === 1 ? parts[0] : Buffer.concat(parts);
  if (data.length === 0 || data.length > 0x7fffffff) throw new Error('修改後的資源包過大，請減少特效選項後再試。');
  const count = Math.ceil(data.length / chunkSize);
  const header = Buffer.from(template.subarray(0, 60));
  const table = Buffer.alloc(count * 4);
  const blocks = [];
  let packed = 0;
  for (let chunk = 0; chunk < count; chunk++) {
    const block = codec.rawBlock(data.subarray(chunk * chunkSize, (chunk + 1) * chunkSize), oodle);
    table.writeUInt32LE(block.length, chunk * 4);
    packed += block.length;
    blocks.push(block);
  }
  header.writeUInt32LE(data.length, 0);
  header.writeUInt32LE(packed, 4);
  header.writeUInt32LE(48 + table.length, 8);
  header.writeBigUInt64LE(BigInt(data.length), 20);
  header.writeBigUInt64LE(BigInt(packed), 28);
  header.writeUInt32LE(count, 36);
  return { size: data.length, bytes: Buffer.concat([header, table, ...blocks]) };
}

// The planner appends new content after the end of each original bundle.
// Move all of that appended content into one new bundle.
function buildPatch(index, changes, read, codec) {
  const template = read(60, index.indexRecord.dataOffset);
  const firstBlock = read(2, index.indexRecord.dataOffset + 12 + template.readUInt32LE(8));
  const oodle = firstBlock[1] & 0x7f;
  const files = index.files;
  const moved = new Map();
  const parts = [];
  let total = 0;
  for (const change of changes) {
    const length = change.additions.reduce((sum, part) => sum + part.length, 0);
    moved.set(change.number, { start: change.originalSize, length, base: total });
    parts.push(...change.additions);
    total += length;
  }

  const tableEnd = files.byteOffset - index.raw.byteOffset - 4;
  let raw;
  let patch;
  if (total > 0) {
    const number = index.bundles.length;
    for (let cursor = 0; cursor < files.length; cursor += 20) {
      const range = moved.get(files.readUInt32LE(cursor + 8));
      if (!range) continue;
      const offset = files.readUInt32LE(cursor + 12);
      if (offset < range.start) continue;
      if (offset + files.readUInt32LE(cursor + 16) > range.start + range.length) throw new Error('修改內容超出範圍');
      files.writeUInt32LE(number, cursor + 8);
      files.writeUInt32LE(range.base + offset - range.start, cursor + 12);
    }
    const encoded = encodeBundle(template, oodle, parts, codec);
    const digest = sha256(encoded.bytes);
    const name = `${steamPatchFolder}/patch-${digest.slice(0, 16)}`;
    const nameBytes = Buffer.from(name, 'utf8');
    const entry = Buffer.alloc(8 + nameBytes.length);
    entry.writeUInt32LE(nameBytes.length, 0);
    nameBytes.copy(entry, 4);
    entry.writeUInt32LE(encoded.size, 4 + nameBytes.length);
    const count = Buffer.alloc(4);
    count.writeUInt32LE(number + 1);
    raw = Buffer.concat([count, index.raw.subarray(4, tableEnd), entry, index.raw.subarray(tableEnd)]);
    patch = { name, digest, bytes: encoded.bytes };
  } else {
    raw = index.raw;
  }
  const bytes = encodeBundle(template, oodle, [raw], codec).bytes;
  return { index: bytes, digest: sha256(bytes), patch };
}

// ---------- Language setting ----------

function iniPath(directory) {
  return join(directory, 'Preferences', 'poe2_production_Config.ini');
}

// latin1 keeps every byte unchanged outside the edited line.
function readIni(directory) {
  const folder = info(join(directory, 'Preferences'));
  if (folder && !folder.isDirectory()) throw new Error(`Preferences 不是一般資料夾：${join(directory, 'Preferences')}`);
  const path = iniPath(directory);
  const stat = info(path);
  if (!stat) return { exists: false, text: '\xef\xbb\xbf', mode: 0o644 };
  requireRegular(path, '遊戲設定檔');
  const data = readRegular(path);
  if ((data[0] === 0xff && data[1] === 0xfe) || (data[0] === 0xfe && data[1] === 0xff) || data.includes(0)) {
    throw new Error(`無法辨識遊戲設定檔的編碼：${path}`);
  }
  return { exists: true, text: data.toString('latin1'), mode: Number(stat.mode) & 0o777 };
}

function splitIni(text) {
  const bom = text.startsWith('\xef\xbb\xbf') ? text.slice(0, 3) : '';
  const body = text.slice(bom.length);
  const lines = body.match(/[^\n]*\n|[^\n]+$/g) ?? [];
  const eol = body.includes('\r\n') ? '\r\n' : '\n';
  let section;
  let header = -1;
  let entry = -1;
  let value;
  lines.forEach((line, position) => {
    const heading = line.match(/^\s*\[([^\]]*)\]/);
    if (heading) {
      section = heading[1].trim().toUpperCase();
      if (section === 'LANGUAGE' && header < 0) header = position;
      return;
    }
    const setting = section === 'LANGUAGE' && entry < 0 ? line.match(/^\s*language\s*=\s*([^\r\n]*)/i) : null;
    if (setting) {
      entry = position;
      value = setting[1].trim();
    }
  });
  return { bom, lines, eol, header, entry, value };
}

function endLine(lines, position, eol) {
  if (position >= 0 && !lines[position].endsWith('\n')) lines[position] += eol;
}

function withLanguage(text, locale) {
  const ini = splitIni(text);
  const { lines, eol } = ini;
  const setting = `language=${locale}`;
  if (ini.entry >= 0) {
    lines[ini.entry] = lines[ini.entry].replace(/^(\s*language\s*=\s*)[^\r\n]*/i, (_, key) => key + locale);
  } else if (ini.header >= 0) {
    endLine(lines, ini.header, eol);
    lines.splice(ini.header + 1, 0, setting + eol);
  } else {
    endLine(lines, lines.length - 1, eol);
    lines.push(`[LANGUAGE]${eol}`, setting + eol);
  }
  return ini.bom + lines.join('');
}

function withoutLanguage(text, dropSection) {
  const ini = splitIni(text);
  if (ini.entry < 0) return text;
  ini.lines.splice(ini.entry, 1);
  if (dropSection) {
    const next = ini.lines[ini.header + 1];
    if (next === undefined || /^\s*\[/.test(next)) ini.lines.splice(ini.header, 1);
  }
  return ini.bom + ini.lines.join('');
}

function languageRecordPath(directory) {
  return join(directory, steamBackupFolder, 'language.json');
}

function readLanguageRecord(directory) {
  const path = languageRecordPath(directory);
  if (!info(path)) return undefined;
  let record;
  try {
    record = JSON.parse(readRegular(path).toString('utf8'));
  } catch {
    record = undefined;
  }
  if (!record || typeof record.createdFile !== 'boolean' || typeof record.addedSection !== 'boolean' ||
      !(record.previous === null || (typeof record.previous === 'string' && !/[\r\n]/.test(record.previous)))) {
    throw new Error(`語言設定的還原紀錄已損毀：${path}`);
  }
  return record;
}

function setLanguage(directory, locale) {
  const ini = readIni(directory);
  const parsed = splitIni(ini.text);
  if (!readLanguageRecord(directory)) {
    ensureFolder(join(directory, steamBackupFolder), '備份資料夾');
    const record = {
      createdFile: !ini.exists,
      addedSection: parsed.header < 0,
      previous: parsed.entry >= 0 ? parsed.value : null,
    };
    writeAtomic(languageRecordPath(directory), Buffer.from(JSON.stringify(record, null, 2) + '\n'), 0o600);
  }
  if (parsed.value !== locale) {
    ensureFolder(join(directory, 'Preferences'), 'Preferences 資料夾');
    writeAtomic(iniPath(directory), Buffer.from(withLanguage(ini.text, locale), 'latin1'), ini.mode);
  }
  console.log(`遊戲語言設定已設為 ${locale}。`);
}

function restoreLanguage(directory) {
  const record = readLanguageRecord(directory);
  if (!record) return;
  const ini = readIni(directory);
  if (ini.exists) {
    const text = record.previous !== null ? withLanguage(ini.text, record.previous) : withoutLanguage(ini.text, record.addedSection);
    if (record.createdFile && text.replace(/^\xef\xbb\xbf/, '').trim() === '') unlinkSync(iniPath(directory));
    else if (text !== ini.text) writeAtomic(iniPath(directory), Buffer.from(text, 'latin1'), ini.mode);
    console.log('已還原原本的遊戲語言設定。');
  }
  unlinkSync(languageRecordPath(directory));
}

// ---------- Backup state ----------
// state.json lists every patched index that may be live. It is written before the
// live index changes, so after an interruption the live index digest tells what happened.

const layout = directory => {
  const bundles = join(directory, 'Bundles2');
  const backup = join(directory, steamBackupFolder);
  return {
    directory,
    bundles,
    index: join(bundles, indexName),
    backup,
    state: join(backup, 'state.json'),
    patches: join(bundles, steamPatchFolder),
    savedOriginal: digest => join(backup, `original-${digest}.bin`),
    savedIndex: digest => join(backup, `patched-${digest}.bin`),
    savedPatch: digest => join(backup, `bundle-${digest}.bin`),
  };
};

function validPatch(patch) {
  return patch && sha256Pattern.test(patch.digest) && typeof patch.settings === 'object' && patch.settings !== null &&
    (patch.bundle === null || (patchBundleName.test(patch.bundle?.name) && sha256Pattern.test(patch.bundle?.digest)));
}

function readState(files) {
  if (!info(files.backup)) return undefined;
  requireFolder(files.backup, '備份資料夾');
  if (!info(files.state)) return undefined;
  let state;
  try {
    state = JSON.parse(readRegular(files.state).toString('utf8'));
  } catch {
    state = undefined;
  }
  if (state?.format !== 'steam-1' || !sha256Pattern.test(state.original) || typeof state.build !== 'string' ||
      !Array.isArray(state.patches) || !state.patches.every(validPatch)) {
    throw new Error(`Steam 版的還原紀錄已損毀：${files.state}。${repairHint}之後刪除 ${files.backup} 資料夾。`);
  }
  return state;
}

function writeState(files, state) {
  writeAtomic(files.state, Buffer.from(JSON.stringify(state, null, 2) + '\n'), 0o600);
}

function referencesPatch(index) {
  return index.bundles.some(bundle => bundle.name.toLowerCase().startsWith(`${steamPatchFolder.toLowerCase()}/`));
}

function classify(state, digest) {
  if (!state) return { kind: 'fresh' };
  if (state.original === digest) return { kind: 'original' };
  const patch = state.patches.find(item => item.digest === digest);
  return patch ? { kind: 'patched', patch } : { kind: 'replaced' };
}

const verifyHint = '請在 Steam 對 Path of Exile 2 按右鍵，選「內容 → 已安裝的檔案 → 驗證遊戲檔案的完整性」，完成後重新開啟啟動器再套用。';

// A record from another game version is stale: Steam may already have replaced the
// index, and a cached patch must never be put back on top of newer files.
function staleRecord(state, build, manifest) {
  return Boolean(state) && (state.build !== build || state.steamBuild !== manifest.buildId);
}

// Returns true when the index still holds this tool's patch from the previous version.
function discardStale(files, engine, state, build) {
  const ours = parseIndexFile(files, engine, files.index).ours;
  console.log(`Steam 已將 Path of Exile 2 從 ${state.build} 更新為 ${build}，舊版的中文化備份不再使用。`);
  prune(files, undefined, undefined);
  return ours;
}

function withLock(files, action) {
  ensureFolder(files.backup, '備份資料夾');
  const lock = join(files.backup, 'lock');
  const mine = temporaryBeside(lock);
  writeNew(mine, Buffer.from(String(process.pid)), 0o600);
  try {
    for (let attempt = 0; ; attempt++) {
      try {
        linkSync(mine, lock);
        break;
      } catch (error) {
        if (error.code !== 'EEXIST') {
          // Volumes without hard links.
          try {
            writeNew(lock, Buffer.from(String(process.pid)), 0o600);
            break;
          } catch (fallback) {
            if (fallback.code !== 'EEXIST') throw fallback;
          }
        }
        const holder = Number(readRegular(lock).toString());
        let alive = false;
        if (Number.isInteger(holder) && holder > 0) {
          try {
            process.kill(holder, 0);
            alive = true;
          } catch (probe) {
            alive = probe.code === 'EPERM';
          }
        }
        if (alive || attempt > 0) throw new Error('另一個中文化程序正在處理這個遊戲資料夾，請等它完成後再試。');
        removeQuietly(lock);
      }
    }
  } finally {
    removeQuietly(mine);
  }
  try {
    return action();
  } finally {
    removeQuietly(lock);
    try {
      rmdirSync(files.backup);
    } catch {
      // Backups remain.
    }
  }
}

// ---------- Operations ----------

function readBuild(directory) {
  const plist = join(directory, steamGameApp, 'Contents/Info.plist');
  if (!exists(plist)) throw new Error(`找不到 Steam 版遊戲程式：${plist}`);
  const build = execFileSync('/usr/libexec/PlistBuddy', ['-c', 'Print :CFBundleVersion', plist], { encoding: 'utf8' }).trim();
  if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/.test(build)) throw new Error('無法識別 PoE 2 客戶端版本');
  return build;
}

function validateStructure(files) {
  if (!exists(join(files.directory, steamGameApp, 'Contents/Info.plist'))) {
    throw new Error(`這個資料夾不是完整的 Steam 版 PoE 2：找不到 ${steamGameApp}`);
  }
  requireFolder(files.bundles, 'Bundles2 資料夾');
  requireRegular(files.index, 'Steam 版索引檔');
  if (info(files.patches)) requireFolder(files.patches, '中文化資源資料夾');
  return readBuild(files.directory);
}

function liveIndex(files) {
  const revision = requireRegular(files.index, 'Steam 版索引檔');
  const digest = sha256(readRegular(files.index));
  if (!sameFile(revision, info(files.index))) throw new Error('讀取期間索引檔有變動，請稍後再試。');
  return { revision, digest };
}

function installFile(path, data, digest) {
  if (fileDigest(path) === digest) return;
  writeAtomic(path, data);
  if (fileDigest(path) !== digest) throw new Error(`寫入後校驗不符：${path}`);
}

function replaceIndex(files, context, live, data, digest) {
  const temporary = temporaryBeside(files.index);
  writeNew(temporary, data, Number(live.revision.mode) & 0o777);
  let keep = false;
  try {
    if (fileDigest(temporary) !== digest) throw new Error('暫存索引檔校驗不符');
    context.guard();
    if (!sameFile(live.revision, info(files.index))) throw new Error('處理期間 Steam 索引檔有變動，已停止。請稍後再試。');
    let swapped = true;
    try {
      context.swap(temporary, files.index);
    } catch (error) {
      if (fileDigest(files.index) !== digest) {
        if (!sameFile(live.revision, info(files.index))) throw error;
        // Some external volumes cannot swap atomically.
        swapped = false;
        renameSync(temporary, files.index);
      }
    }
    if (swapped && !sameFile(live.revision, info(temporary))) {
      try {
        context.swap(temporary, files.index);
      } catch {
        keep = true;
      }
      throw new Error('換檔時偵測到 Steam 索引檔有其他變動，已停止。');
    }
    if (fileDigest(files.index) !== digest) throw new Error('寫入索引檔後校驗不符');
  } finally {
    if (!keep) removeQuietly(temporary);
  }
}

function patchInstalled(files, patch) {
  return !patch.bundle || fileDigest(bundleFile(files.bundles, patch.bundle.name)) === patch.bundle.digest;
}

function installPatchBundle(files, patch) {
  if (patchInstalled(files, patch)) return;
  const saved = files.savedPatch(patch.bundle.digest);
  if (fileDigest(saved) !== patch.bundle.digest) throw new Error(`中文化資源包遺失或損毀，備份也無法使用。${repairHint}`);
  ensureFolder(files.patches, '中文化資源資料夾');
  installFile(bundleFile(files.bundles, patch.bundle.name), readRegular(saved), patch.bundle.digest);
}

function cleanTemporaries(folder) {
  if (!info(folder)?.isDirectory()) return;
  for (const name of readdirSync(folder)) {
    if (/^\.poe2-steam-tmp-[0-9a-f]{12}$/.test(name)) removeQuietly(join(folder, name));
  }
}

// Removes only files this tool created. `keep` stays cached in the backup folder.
function prune(files, state, keep, installed = Boolean(keep)) {
  if (info(files.patches)?.isDirectory()) {
    for (const name of readdirSync(files.patches)) {
      if (/^patch-[0-9a-f]{16}\.bundle\.bin$/.test(name) && (!installed || `${steamPatchFolder}/${name}` !== `${keep?.bundle?.name}.bundle.bin`)) {
        removeQuietly(join(files.patches, name));
      }
    }
    try {
      rmdirSync(files.patches);
    } catch {
      // Still in use or holds unrelated files.
    }
  }
  const wanted = new Set();
  if (state) {
    wanted.add(files.savedOriginal(state.original));
    if (keep) {
      wanted.add(files.savedIndex(keep.digest));
      if (keep.bundle) wanted.add(files.savedPatch(keep.bundle.digest));
    }
    if (state.patches.length !== (keep ? 1 : 0)) writeState(files, { ...state, patches: keep ? [keep] : [] });
  } else if (info(files.state)) {
    removeQuietly(files.state);
  }
  if (!info(files.backup)?.isDirectory()) return;
  for (const name of readdirSync(files.backup)) {
    const path = join(files.backup, name);
    if (/^(original|patched|bundle)-[0-9a-f]{64}\.bin$/.test(name) && !wanted.has(path)) removeQuietly(path);
  }
}

function parseIndexFile(files, engine, path) {
  return engine.inspect({ bundles: files.bundles, index: path }, index => ({ ours: referencesPatch(index) }));
}

function sameSettings(a, b) {
  return JSON.stringify(a) === JSON.stringify(b);
}

function launchSteam(directory) {
  if (directory) noteIfUnsupported('steam', directory);
  execFileSync('/usr/bin/open', [`steam://rungameid/${steamAppId}`]);
  console.log('已透過 Steam 開啟 Path of Exile 2。');
}

function verifyPlan(plan, verified, expectedDigest) {
  if (verified.redirects > 0 || verified.descriptionChanges > 0 || verified.fontChanges > 0 ||
      verified.fontContent !== plan.fontContent || verified.digest !== expectedDigest ||
      verified.tables !== plan.tables || verified.imageResources !== plan.imageResources ||
      verified.descriptions !== plan.descriptions || verified.localized !== plan.localized ||
      verified.skipped.join('\n') !== plan.skipped.join('\n') ||
      verified.filterPreserved.join('\n') !== plan.filterPreserved.join('\n') || verified.charactersRedirected) {
    throw new Error('新版索引的讀回驗證失敗，遊戲檔案未更動。');
  }
}

// engine supplies the shared planner from apply.mjs.
export function runSteam(directory, { mode, launch }, engine) {
  const files = layout(directory);
  console.log(`Steam 版遊戲資料夾：${directory}`);

  if (mode === 'check') {
    const problem = steamProblem(findManifest(directory));
    if (problem) console.warn(`[注意] ${problem}`);
    const build = validateStructure(files);
    console.log(`正在檢查 PoE 2 ${build} 的 Steam 版索引（模式 ${engine.settings.patchMode}）。`);
    const state = readState(files);
    const status = classify(state, liveIndex(files).digest);
    if (status.kind === 'patched') console.log(`目前已套用：${engine.label(status.patch.settings)}`);
    if (status.kind === 'replaced') console.log('Steam 已更新或修復索引檔，先前的中文化已失效。');
    engine.report(engine.plan({ bundles: files.bundles, index: files.index }, false, false), 'check');
    return;
  }

  const manifest = requireSteamIdle(directory);
  const build = validateStructure(files);
  let updated = false;
  const context = {
    swap: engine.swap,
    guard() {
      engine.assertClosed(directory);
      const now = requireSteamIdle(directory);
      if (now.buildId !== manifest.buildId || readBuild(directory) !== build) {
        throw new Error('處理期間 Steam 版 PoE 2 已更新，請更新完成後再試。');
      }
    },
  };
  context.guard();
  // Fail on an unreadable settings file before changing anything.
  readIni(directory);
  readLanguageRecord(directory);

  withLock(files, () => {
    for (const folder of [files.backup, files.bundles, files.patches]) cleanTemporaries(folder);
    const live = liveIndex(files);
    let state = readState(files);
    let status = classify(state, live.digest);

    if (staleRecord(state, build, manifest)) {
      updated = true;
      if (parseIndexFile(files, engine, files.index).ours) {
        throw new Error(`Steam 更新後，遊戲索引仍是舊版的中文化檔案。${verifyHint}`);
      }
      discardStale(files, engine, state, build);
      state = undefined;
      status = { kind: 'fresh' };
    }

    if (status.kind === 'fresh' || status.kind === 'replaced') {
      if (parseIndexFile(files, engine, files.index).ours) {
        throw new Error(`目前的索引檔含有中文化內容，但找不到相符的還原紀錄。${repairHint}`);
      }
      if (status.kind === 'replaced') {
        console.log(`Steam 已更新或修復遊戲檔案，舊的備份（PoE 2 ${state.build}）不再使用。`);
        prune(files, undefined, undefined);
        state = undefined;
        status = { kind: 'fresh' };
      }
    }

    const original = () => {
      const path = files.savedOriginal(state.original);
      if (fileDigest(path) !== state.original) throw new Error(`原始索引備份遺失或損毀：${path}。${repairHint}`);
      return path;
    };
    // A byte-identical patched index means Steam has not replaced it, even if
    // another depot of the game was updated in the meantime.

    if (mode === 'restore') {
      if (status.kind === 'patched') {
        const data = readRegular(original());
        replaceIndex(files, context, live, data, state.original);
        console.log(`已還原套用前的 Steam 版索引（PoE 2 ${build}）。`);
      } else {
        if (status.kind === 'fresh') engine.assertUnpatched({ bundles: files.bundles, index: files.index });
        console.log(`目前已是原版 Steam 遊戲檔（PoE 2 ${build}）。`);
      }
      restoreLanguage(directory);
      const cached = status.patch ?? state?.patches.find(patch => fileDigest(files.savedIndex(patch.digest)) === patch.digest);
      prune(files, state, cached, false);
      return;
    }

    const finish = patch => {
      context.guard();
      setLanguage(directory, engine.locale);
      prune(files, state, patch);
    };

    if (status.kind === 'patched') {
      if (sameSettings(status.patch.settings, engine.settings)) {
        installPatchBundle(files, status.patch);
        console.log(`目前已是這個版本的繁中版（${engine.label(engine.settings)}）。`);
        finish(status.patch);
        return;
      }
      console.log(`將從「${engine.label(status.patch.settings)}」切換為「${engine.label(engine.settings)}」。`);
    } else if (status.kind === 'original') {
      const cached = state.patches.find(patch => sameSettings(patch.settings, engine.settings) &&
        fileDigest(files.savedIndex(patch.digest)) === patch.digest &&
        (!patch.bundle || fileDigest(files.savedPatch(patch.bundle.digest)) === patch.bundle.digest));
      if (cached) {
        installFile(files.savedOriginal(live.digest), readRegular(files.index), live.digest);
        installPatchBundle(files, cached);
        replaceIndex(files, context, live, readRegular(files.savedIndex(cached.digest)), cached.digest);
        console.log(`已換上這個版本先前驗證的繁中版（${engine.label(engine.settings)}）。`);
        finish(cached);
        return;
      }
    }

    // Always plan from the original index. The live files stay as they are until the new ones are verified.
    const source = status.kind === 'patched' ? original() : files.index;
    const originalDigest = status.kind === 'patched' ? state.original : live.digest;
    console.log(`正在檢查 PoE 2 ${build} 的 Steam 版索引（模式 ${engine.settings.patchMode}）。`);
    const plan = engine.plan({ bundles: files.bundles, index: source }, true, true);
    if (plan.digest !== originalDigest) throw new Error('準備套用時索引檔已變動，請重新執行。');
    engine.report(plan, 'apply');

    const built = plan.steamPatch;
    const patch = {
      digest: built.digest,
      settings: engine.settings,
      bundle: built.patch ? { name: built.patch.name, digest: built.patch.digest } : null,
    };
    installFile(files.savedIndex(built.digest), built.index, built.digest);
    const overrides = new Map();
    if (built.patch) {
      installFile(files.savedPatch(built.patch.digest), built.patch.bytes, built.patch.digest);
      overrides.set(built.patch.name, files.savedPatch(built.patch.digest));
    }
    console.log('重新讀取新版索引，核對繁中資源。');
    const staged = { bundles: files.bundles, index: files.savedIndex(built.digest), overrides };
    verifyPlan(plan, engine.plan(staged, false, false), built.digest);
    engine.verifyContents(staged, plan.effectContents);

    if (source === files.index) installFile(files.savedOriginal(originalDigest), readRegular(files.index), originalDigest);
    const previous = status.kind === 'patched' ? [status.patch] : [];
    state = { format: 'steam-1', build, steamBuild: manifest.buildId, original: originalDigest, patches: [...previous, patch] };
    writeState(files, state);
    installPatchBundle(files, patch);
    replaceIndex(files, context, live, built.index, built.digest);
    finish(patch);
    console.log(`原始索引已備份至 ${files.backup}`);
    engine.reportDone(plan, built.digest);
  });

  if (launch && updated) {
    console.log('遊戲剛更新，這次不自動開啟遊戲。請先確認遊戲正常，再從啟動器開啟。');
  } else if (launch && (mode === 'play' || mode === 'restore')) {
    launchSteam(directory);
  }
}

export function diagnoseSteam(directory, engine) {
  const files = layout(directory);
  const problems = [];
  let checked = 0;
  const check = (label, path, action) => {
    checked++;
    try {
      const note = action();
      console.log(`[正常] ${label}${note ? ` — ${note}` : ''}`);
      return true;
    } catch (error) {
      console.log(`[有問題] ${label} — ${error.message}`);
      problems.push(path);
      return false;
    }
  };
  console.log('PoE 2 Steam 版遊戲檔案檢查（唯讀，不會修改遊戲檔案）');
  console.log(`實際遊戲目錄：${directory}`);
  check('Steam 安裝狀態', manifestPath(dirname(dirname(directory))), () => `build ${requireSteamIdle(directory).buildId}`);
  const build = check('遊戲程式與資料夾結構', directory, () => `PoE 2 ${validateStructure(files)}`) ? readBuild(directory) : undefined;

  let state;
  let digest;
  let names = [];
  if (info(files.index)) {
    check('目前索引 Bundles2/_.index.bin', files.index, () => {
      digest = liveIndex(files).digest;
      names = engine.inspect({ bundles: files.bundles, index: files.index }, index => index.bundles.map(bundle => bundle.name));
      return `${names.length} 個資源包`;
    });
  }
  if (names.length) {
    check('資源包是否齊全', files.bundles, () => {
      // The shared index also lists shader caches for other platforms, which the macOS client does not ship.
      const otherPlatformShaders = /^Shaders(?:AGC|XS|DX11|DX12|Vulkan)\//i;
      const missing = names.filter(name => !otherPlatformShaders.test(name) && !exists(bundleFile(files.bundles, name)));
      if (missing.length) throw new Error(`缺少 ${missing.length} 個資源包，例如 ${missing.slice(0, 3).join('、')}`);
    });
  }
  check('還原紀錄', files.state, () => {
    state = readState(files);
    readLanguageRecord(directory);
    if (!digest) return undefined;
    const status = classify(state, digest);
    if (status.kind === 'patched') {
      if (!patchInstalled(files, status.patch)) throw new Error('中文化資源包遺失或損毀');
      return `已套用 ${engine.label(status.patch.settings)}`;
    }
    if (referencesPatch({ bundles: names.map(name => ({ name })) })) throw new Error(`索引含有中文化內容但沒有相符紀錄。${repairHint}`);
    return status.kind === 'replaced' ? 'Steam 已更新索引，舊備份不會再使用' : '目前為原版';
  });
  const manifest = findManifest(directory);
  if (state && build && manifest && staleRecord(state, build, manifest)) {
    const patched = digest && classify(state, digest).kind === 'patched';
    check('遊戲更新狀態', files.state, () => {
      throw new Error(patched
        ? `遊戲已從 ${state.build} 更新為 ${build}，但索引仍是舊版的中文化檔案，Steam 會判定檔案毀損。${verifyHint}`
        : `遊戲已從 ${state.build} 更新為 ${build}，舊版的中文化已失效。下次套用時會自動捨棄舊備份並重新製作。`);
    });
  }
  if (state && digest && classify(state, digest).kind !== 'replaced') {
    const saved = files.savedOriginal(state.original);
    check('原始索引備份', saved, () => {
      if (fileDigest(saved) !== state.original) throw new Error('備份遺失或校驗不符');
    });
  }
  check('遊戲語言設定', iniPath(directory), () => {
    const ini = readIni(directory);
    return ini.exists ? (splitIni(ini.text).value ?? '未設定（預設英文）') : '尚未建立設定檔';
  });

  console.log(`檢查完成：共檢查 ${checked} 項，${problems.length} 項有問題。`);
  for (const path of problems) console.log(`有問題的檔案：${path}`);
  if (problems.length) {
    console.log('請保留這些檔案與備份，並將檢查結果提供給工具作者。');
    process.exitCode = 2;
  }
}
