import { execFileSync } from 'node:child_process';
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { parseKeyValues, getPath } from './vdf-tree.mjs';

export function steamRoot() {
  const override = process.env.POE2_STEAM_DIR;
  if (override) return override;
  return join(process.env.HOME ?? '', 'Library/Application Support/Steam');
}

function isAccountFolder(name) {
  return name.length > 0 && name !== '0' && /^\d+$/.test(name);
}

function localConfigPath(steamDir, account) {
  return join(steamDir, 'userdata', account, 'config', 'localconfig.vdf');
}

function modificationTime(path) {
  try {
    return statSync(path).mtimeMs;
  } catch {
    return 0;
  }
}

export function resolveLocalConfigPath() {
  const root = steamRoot();
  const userdata = join(root, 'userdata');
  const configs = new Map();
  for (const account of readdirSync(userdata)) {
    if (!isAccountFolder(account)) continue;
    const file = localConfigPath(root, account);
    if (existsSync(file)) configs.set(account, file);
  }
  if (configs.size <= 1) return configs.values().next().value;
  const loginUsersPath = join(root, 'config', 'loginusers.vdf');
  let loginTree;
  try {
    loginTree = parseKeyValues(readFileSync(loginUsersPath, 'utf8'));
  } catch {
    loginTree = undefined;
  }
  const users = getPath(loginTree ?? [], ['users']);
  let recent;
  let newest;
  let newestTime = -1;
  let newestAuto = false;
  let listed = 0;
  let onlyListed;
  if (Array.isArray(users)) {
    for (const entry of users) {
      if (!Array.isArray(entry) || entry.length < 2 || !Array.isArray(entry[1])) continue;
      const accountId64 = Number(entry[0]);
      const account = String(accountId64 - 76561197960265728);
      if (!configs.has(account)) continue;
      listed++;
      onlyListed = account;
      if (getPath(entry[1], ['MostRecent']) === '1') recent ??= account;
      const stamp = getPath(entry[1], ['timestamp']);
      const time = typeof stamp === 'string' ? Number(stamp) : 0;
      const autoLogin = getPath(entry[1], ['AutoLogin']) === '1';
      if (time > newestTime || (time === newestTime && autoLogin && !newestAuto)) {
        newest = account;
        newestTime = time;
        newestAuto = autoLogin;
      }
    }
  }
  if (recent && configs.has(recent)) return configs.get(recent);
  if (listed === 1 && onlyListed) return configs.get(onlyListed);
  if (newest && newestTime > 0) return configs.get(newest);
  let best;
  for (const [account, file] of configs) {
    if (!best || modificationTime(file) > modificationTime(best)) best = file;
  }
  return best;
}

export function accountFromConfig(configPath) {
  if (!configPath) return undefined;
  const parts = configPath.split('/');
  const index = parts.lastIndexOf('config');
  return index >= 2 ? parts[index - 2] : undefined;
}

export function steamRunning() {
  if (process.env.POE2_STEAM_DIR && process.env.POE2_TEST_STEAM_RUNNING === '1') return true;
  try {
    execFileSync('/usr/bin/pgrep', ['-qx', 'steam']);
    return true;
  } catch {
    return false;
  }
}