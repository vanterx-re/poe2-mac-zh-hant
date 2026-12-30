import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
  chmodSync, copyFileSync, cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync,
} from 'node:fs';
import { dirname, join } from 'node:path';
import {
  bundledRuntimeReady, bundleRuntimeRoot, installedRuntimeRoot, libraryName, peerFileName,
  peerProtocol, toolRootFromModule,
} from './paths.mjs';
import { installSteamLaunchOptions, uninstallSteamLaunchOptions } from './steam-setup.mjs';

/** Same file the injection dylib reads (`zhctl_settings.m` → `settings.json`). */
const settingsFileName = 'settings.json';
const legacySettingsFileName = 'controller-settings.json';

function settingsPath() {
  return join(installedRuntimeRoot(), settingsFileName);
}

function readSettingsFile() {
  const path = settingsPath();
  if (existsSync(path)) {
    try {
      return JSON.parse(readFileSync(path, 'utf8'));
    } catch {
      return undefined;
    }
  }
  const legacy = join(installedRuntimeRoot(), legacySettingsFileName);
  if (existsSync(legacy)) {
    try {
      const data = JSON.parse(readFileSync(legacy, 'utf8'));
      writeSettingsFile({ enabled: Boolean(data.enabled), rumble: true, panel_fix: true, menu_icon: true });
      rmSync(legacy);
      return data;
    } catch {
      return undefined;
    }
  }
  return undefined;
}

function writeSettingsFile(body) {
  const path = settingsPath();
  mkdirSync(dirname(path), { recursive: true });
  const merged = {
    rumble: true,
    panel_fix: true,
    menu_icon: true,
    ...readSettingsFile(),
    ...body,
  };
  writeFileSync(path, `${JSON.stringify(merged, null, 2)}\n`, { mode: 0o600 });
}

export function loadUserSettings() {
  const data = readSettingsFile();
  return { enabled: Boolean(data?.enabled) };
}

export function saveUserSettings(settings) {
  writeSettingsFile(settings);
}

function digest(path) {
  return createHash('sha256').update(readFileSync(path)).digest('hex');
}

export function installRuntimeFiles(toolRoot = toolRootFromModule()) {
  if (!bundledRuntimeReady(toolRoot)) {
    throw new Error('此啟動器尚未包含手把模組（controller-runtime）。');
  }
  const destination = installedRuntimeRoot();
  const source = bundleRuntimeRoot(toolRoot);
  mkdirSync(destination, { recursive: true });
  const copyNames = [libraryName, 'launch.sh', 'launch.zsh', 'verify', 'supported-builds.json'];
  for (const name of copyNames) {
    const from = join(source, name);
    if (!existsSync(from)) continue;
    copyFileSync(from, join(destination, name));
    if (name !== 'supported-builds.json') chmodSync(join(destination, name), 0o755);
  }
  const steamInputFrom = join(source, 'steam_input');
  const steamInputTo = join(destination, 'steam_input');
  if (existsSync(steamInputFrom)) {
    rmSync(steamInputTo, { recursive: true, force: true });
    cpSync(steamInputFrom, steamInputTo, { recursive: true });
  }
  writeFileSync(join(destination, peerFileName), `${peerProtocol}\n`, { mode: 0o644 });
  return destination;
}

export function gameBuildForEdition(edition, directory) {
  const appName = edition === 'steam' ? 'PathOfExileClient.app' : 'Path of Exile 2.app';
  const plist = join(directory, appName, 'Contents/Info.plist');
  return execFileSync('/usr/libexec/PlistBuddy', ['-c', 'Print :CFBundleVersion', plist], { encoding: 'utf8' }).trim();
}

export function readSupportedBuilds() {
  const path = join(installedRuntimeRoot(), 'supported-builds.json');
  try {
    const data = JSON.parse(readFileSync(path, 'utf8'));
    return Array.isArray(data.builds) ? data.builds.map(String) : [];
  } catch {
    return [];
  }
}

export function verifyGameSupported(edition, directory) {
  installRuntimeFiles();
  const build = gameBuildForEdition(edition, directory);
  const verifyPath = join(installedRuntimeRoot(), 'verify');
  const exe = edition === 'steam'
    ? join(directory, 'PathOfExileClient.app/Contents/MacOS/Path of Exile 2')
    : join(directory, 'Path of Exile 2.app/Contents/MacOS/Path of Exile 2');
  if (!existsSync(verifyPath)) {
    return { build, supported: false, reason: '缺少 verify 工具' };
  }
  try {
    execFileSync(verifyPath, [exe], { encoding: 'utf8' });
    return { build, supported: true };
  } catch (error) {
    const text = `${error.stdout ?? ''}${error.stderr ?? ''}`.trim();
    return { build, supported: false, reason: text || error.message };
  }
}

export function enableControllerSupport(toolRoot) {
  installRuntimeFiles(toolRoot);
  installSteamLaunchOptions();
  writeSettingsFile({ enabled: true });
  console.log('已開啟手把支援：Steam 版下次從 Steam 或本啟動器開啟時會載入手把模組。');
  console.log('若 Steam 正在執行，請完全結束後再啟動，啟動參數才會生效。');
}

export function disableControllerSupport() {
  uninstallSteamLaunchOptions();
  writeSettingsFile({ enabled: false });
  console.log('已關閉手把支援，並還原先前的 Steam 啟動參數。');
}

export function controllerWanted() {
  if (process.env.POE2_CONTROLLER_SUPPORT === '0') return false;
  if (process.env.POE2_CONTROLLER_SUPPORT === '1') return true;
  return loadUserSettings().enabled;
}

export function noteIfUnsupported(edition, directory) {
  if (!controllerWanted()) return false;
  const status = verifyGameSupported(edition, directory);
  if (!status.supported) {
    console.warn(`[手把] 此遊戲版本（${status.build}）尚無法載入手把模組，將以一般方式啟動。`);
    if (status.reason) console.warn(`[手把] ${String(status.reason).split('\n')[0]}`);
    return true;
  }
  console.log(`[手把] 此版本（${status.build}）可載入手把模組。`);
  return false;
}