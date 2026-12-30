import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { applicationSupport, installedRuntimeRoot, launcherName } from './paths.mjs';

const oursPattern = /"([^"]*(?:PoE2ZhHantLauncher\/controller-runtime|poe2-mac-(?:controller|gamepad|boost))[^"]*\/launch\.sh)"((?:\s+POE2_[A-Z_]+=\S*)*)(\s*)/g;

export function ourLauncherPath() {
  return join(installedRuntimeRoot(), launcherName);
}

export function hoipangLauncher(project) {
  const folder = join(applicationSupport(), project === 'controller' ? 'poe2-mac-controller' : 'poe2-mac-boost');
  return join(folder, launcherName);
}

function trim(line) {
  return (line ?? '').trim();
}

export function parseOurLauncher(line) {
  if (!line) return [];
  return [...line.matchAll(oursPattern)];
}

function hostPath(line) {
  return parseOurLauncher(line)[0]?.[1];
}

function isShellScript(path) {
  try {
    const data = readFileSync(path);
    return data.length >= 2 && data[0] === 0x23 && data[1] === 0x21;
  } catch {
    return false;
  }
}

/** host: none | self | peer | missing */
export function classifyHost(line) {
  const path = hostPath(line);
  if (!path) return 'none';
  if (!existsSync(path)) return 'missing';
  if (path === ourLauncherPath()) return 'self';
  const peerController = hoipangLauncher('controller');
  const peerBoost = hoipangLauncher('boost');
  if (path === peerController || path === peerBoost) {
    return isShellScript(path) ? 'none' : 'peer';
  }
  return 'none';
}

export function stripOurLaunchers(line) {
  return trim(line.replace(oursPattern, ''));
}

export function rewriteLaunchers(line, newLauncher) {
  const matches = parseOurLauncher(line);
  if (!matches.length) return trim(line);
  let out = line;
  for (let index = matches.length - 1; index >= 0; index--) {
    const match = matches[index];
    const full = match[0];
    const path = match[1];
    const tail = match[3] ?? '';
    if (newLauncher && index === 0) {
      out = out.replace(full, `"${newLauncher}"${tail}`);
    } else {
      out = out.replace(full, '');
    }
  }
  return trim(out);
}

export function withLauncher(line, launcher) {
  const existing = parseOurLauncher(line);
  if (existing.length) return rewriteLaunchers(line, launcher);
  const stripped = stripOurLaunchers(line);
  const snippet = `"${launcher}" %command%`;
  const commandIndex = stripped.indexOf('%command%');
  if (commandIndex >= 0) {
    return trim(stripped.replace('%command%', snippet));
  }
  return trim(`${snippet} ${stripped}`.trim());
}

export function collectLegacySettings(line) {
  const settings = Object.create(null);
  for (const match of parseOurLauncher(line)) {
    for (const token of (match[2] ?? '').trim().split(/\s+/)) {
      const eq = token.indexOf('=');
      if (eq > 0) settings[token.slice(0, eq)] = token.slice(eq + 1);
    }
  }
  return settings;
}