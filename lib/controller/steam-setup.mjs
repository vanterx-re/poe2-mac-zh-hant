import {
  copyFileSync, existsSync, mkdirSync, readFileSync, renameSync, unlinkSync, writeFileSync,
} from 'node:fs';
import { dirname, join } from 'node:path';
import {
  flattenKeys, getPath, launchOptionsPath, parseKeyValues, putPath, removePath,
  roundTripOk, steamInputPath, writeKeyValues,
} from './vdf-tree.mjs';
import { accountFromConfig, resolveLocalConfigPath, steamRunning } from './steam-account.mjs';
import {
  classifyHost, collectLegacySettings, ourLauncherPath, stripOurLaunchers, withLauncher,
} from './shared-launch.mjs';
import { installedRuntimeRoot, previousLaunchFile, steamInputBackupFile } from './paths.mjs';

const steamInputOn = '2';

function loadConfig(path) {
  const text = readFileSync(path, 'utf8');
  const tree = parseKeyValues(text);
  if (!tree || !roundTripOk(tree)) throw new Error('無法安全讀取 Steam 設定檔。');
  return { text, tree };
}

function onlyChanged(before, after, allowedPaths) {
  const flatBefore = flattenKeys(before);
  const flatAfter = flattenKeys(after);
  const allowed = new Set(allowedPaths.map(parts => `/${parts.join('/')}`.toLowerCase()));
  for (const key of Object.keys(flatBefore)) {
    if (allowed.has(key)) continue;
    if (flatBefore[key] !== flatAfter[key]) return false;
  }
  for (const key of Object.keys(flatAfter)) {
    if (allowed.has(key)) continue;
    if (!(key in flatBefore)) return false;
  }
  return true;
}

function atomicWrite(path, text) {
  const backup = `${path}.poe2zh-launcher.bak`;
  const temporary = `${path}.poe2zh-launcher.new`;
  if (existsSync(backup)) unlinkSync(backup);
  copyFileSync(path, backup);
  writeFileSync(temporary, text, 'utf8');
  renameSync(temporary, path);
}

function saveTree(path, before, after, allowedPaths) {
  if (!onlyChanged(before, after, allowedPaths)) {
    throw new Error('編輯會改到其他 Steam 設定，已取消寫入。');
  }
  const text = writeKeyValues(after);
  const parsed = parseKeyValues(text);
  if (!parsed || JSON.stringify(parsed) !== JSON.stringify(after)) {
    throw new Error('寫入後無法讀回 Steam 設定，已取消。');
  }
  atomicWrite(path, text);
}

function readJson(path) {
  try {
    return JSON.parse(readFileSync(path, 'utf8'));
  } catch {
    return undefined;
  }
}

function writeJson(path, value) {
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, `${JSON.stringify(value, null, 2)}\n`, { mode: 0o600 });
}

export function readLaunchOptionsLine(configPath) {
  const { tree } = loadConfig(configPath);
  const raw = getPath(tree, launchOptionsPath());
  return typeof raw === 'string' ? raw.replace(/\\"/g, '"').replace(/\\\\/g, '\\') : '';
}

export function installSteamLaunchOptions() {
  if (steamRunning()) throw new Error('請先完全結束 Steam，再開啟手把支援（Steam 只在啟動時讀取啟動參數）。');
  const configPath = resolveLocalConfigPath();
  if (!configPath) throw new Error('找不到 Steam 帳號設定。請先登入並啟動過 Steam 一次。');
  const { tree } = loadConfig(configPath);
  const before = JSON.parse(JSON.stringify(tree));
  const currentLine = readLaunchOptionsLine(configPath);
  const host = classifyHost(currentLine);
  const launcher = ourLauncherPath();
  if (!existsSync(launcher)) throw new Error('手把執行檔尚未安裝，請先更新啟動器或重新安裝手把模組。');

  const previousFile = join(installedRuntimeRoot(), previousLaunchFile);
  let nextLine = currentLine;
  if (host !== 'self' && host !== 'peer') {
    const stripped = stripOurLaunchers(currentLine);
    const kept = !stripped || stripped === '%command%' ? null : stripped;
    if (!readJson(previousFile)) writeJson(previousFile, { launch_options: kept });
    nextLine = withLauncher(currentLine, launcher);
  }
  const inputFile = join(installedRuntimeRoot(), steamInputBackupFile);
  const steamInput = getPath(tree, steamInputPath());
  if (!readJson(inputFile)) {
    writeJson(inputFile, { steam_input: typeof steamInput === 'string' ? steamInput : null });
  }
  let dirty = false;
  if (nextLine !== currentLine) {
    putPath(tree, launchOptionsPath(), nextLine.replace(/\\/g, '\\\\').replace(/"/g, '\\"'));
    dirty = true;
  }
  if (steamInput !== steamInputOn) {
    putPath(tree, steamInputPath(), steamInputOn);
    dirty = true;
  }
  if (dirty) {
    saveTree(configPath, before, tree, [launchOptionsPath(), steamInputPath()]);
  }

  const legacy = collectLegacySettings(currentLine);
  return { configPath, account: accountFromConfig(configPath), legacy };
}

export function uninstallSteamLaunchOptions() {
  if (steamRunning()) throw new Error('請先完全結束 Steam，再關閉手把支援。');
  const configPath = resolveLocalConfigPath();
  const previousFile = join(installedRuntimeRoot(), previousLaunchFile);
  const inputFile = join(installedRuntimeRoot(), steamInputBackupFile);
  if (!configPath) {
    for (const file of [previousFile, inputFile]) {
      if (existsSync(file)) unlinkSync(file);
    }
    return;
  }
  const { tree } = loadConfig(configPath);
  const before = JSON.parse(JSON.stringify(tree));
  const currentLine = readLaunchOptionsLine(configPath);
  const host = classifyHost(currentLine);
  const launcher = ourLauncherPath();
  let line = currentLine;
  let dirty = false;
  if (host === 'self' || (host === 'missing' && currentLine.includes(launcher))) {
    const state = readJson(previousFile);
    const previous = state?.launch_options;
    line = stripOurLaunchers(currentLine);
    if (typeof previous === 'string' && previous && previous !== '%command%') {
      putPath(tree, launchOptionsPath(), previous.replace(/\\/g, '\\\\').replace(/"/g, '\\"'));
    } else if (!line || line === '%command%') {
      removePath(tree, launchOptionsPath());
    } else {
      putPath(tree, launchOptionsPath(), line.replace(/\\/g, '\\\\').replace(/"/g, '\\"'));
    }
    dirty = true;
    if (existsSync(previousFile)) unlinkSync(previousFile);
  }

  const inputState = readJson(inputFile);
  if (inputState) {
    const prior = inputState.steam_input;
    if (prior === null || prior === undefined) removePath(tree, steamInputPath());
    else putPath(tree, steamInputPath(), prior);
    dirty = true;
    unlinkSync(inputFile);
  }
  if (dirty) saveTree(configPath, before, tree, [launchOptionsPath(), steamInputPath()]);
}