import { existsSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const steamAppId = '2694490';
export const supportFolderName = 'PoE2ZhHantLauncher';
export const runtimeFolderName = 'controller-runtime';
export const libraryName = 'libpoe2zhcontroller.dylib';
export const launcherName = 'launch.sh';
export const launcherScriptName = 'launch.zsh';
export const peerFileName = 'peer';
export const previousLaunchFile = 'launch-previous.json';
export const steamInputBackupFile = 'steam-input-previous.json';
export const peerProtocol = 1;

export function applicationSupport() {
  return join(homedir(), 'Library/Application Support');
}

export function installedRuntimeRoot() {
  return join(applicationSupport(), supportFolderName, runtimeFolderName);
}

/** Bundle source inside the tool ZIP (next to apply.mjs). */
export function bundleRuntimeRoot(toolRoot) {
  return join(toolRoot, runtimeFolderName);
}

export function toolRootFromModule() {
  return dirname(dirname(dirname(fileURLToPath(import.meta.url))));
}

export function bundledRuntimeReady(toolRoot = toolRootFromModule()) {
  const root = bundleRuntimeRoot(toolRoot);
  return existsSync(join(root, libraryName))
    && existsSync(join(root, launcherName))
    && existsSync(join(root, launcherScriptName));
}