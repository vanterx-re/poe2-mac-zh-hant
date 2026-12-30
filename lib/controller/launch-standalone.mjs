import { execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { installedRuntimeRoot, launcherScriptName, libraryName } from './paths.mjs';
import { controllerWanted, noteIfUnsupported } from './runtime.mjs';

export function launchStandaloneWithOptionalController(directory, locale, skipPatch) {
  const app = join(directory, 'Path of Exile 2.app');
  const args = [];
  if (skipPatch) args.push('--nopatch');
  args.push(`--language=${locale}`);
  if (!controllerWanted()) {
    execFileSync('/usr/bin/open', ['-a', app, '--args', ...args]);
    return;
  }
  if (noteIfUnsupported('standalone', directory)) {
    execFileSync('/usr/bin/open', ['-a', app, '--args', ...args]);
    return;
  }
  const lib = join(installedRuntimeRoot(), libraryName);
  const script = join(installedRuntimeRoot(), launcherScriptName);
  if (!existsSync(lib) || !existsSync(script)) {
    execFileSync('/usr/bin/open', ['-a', app, '--args', ...args]);
    return;
  }
  execFileSync('/bin/zsh', [script, app, ...args], { stdio: 'inherit' });
}