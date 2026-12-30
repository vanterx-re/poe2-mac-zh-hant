// Steam KeyValues as nested [key, value|string|child[]] pairs — original tree helpers for localconfig.vdf.
import { steamAppId } from './paths.mjs';

export function parseKeyValues(text) {
  const root = [];
  const stack = [];
  let current = root;
  let key;
  let position = 0;
  const length = text.length;
  const isSpace = c => c === ' ' || c === '\t' || c === '\r' || c === '\n';
  while (position < length) {
    const char = text[position];
    if (isSpace(char)) {
      position++;
      continue;
    }
    if (char === '/' && text[position + 1] === '/') {
      while (position < length && text[position] !== '\n') position++;
      continue;
    }
    if (char === '"') {
      let start = ++position;
      while (position < length && text[position] !== '"') {
        position += text[position] === '\\' ? 2 : 1;
      }
      if (position >= length) return undefined;
      const raw = text.slice(start, position);
      position++;
      const value = raw.replace(/\\(["\\])/g, '$1');
      if (key === undefined) key = value;
      else {
        current.push([key, value]);
        key = undefined;
      }
      continue;
    }
    if (char === '{') {
      if (key === undefined) return undefined;
      const child = [];
      current.push([key, child]);
      stack.push(current);
      current = child;
      key = undefined;
      position++;
      continue;
    }
    if (char === '}') {
      if (!stack.length) return undefined;
      current = stack.pop();
      key = undefined;
      position++;
      continue;
    }
    return undefined;
  }
  if (stack.length || key !== undefined) return undefined;
  return root;
}

export function writeKeyValues(node, depth = 0) {
  const indent = '\t'.repeat(depth);
  let out = '';
  for (const [name, value] of node) {
    if (Array.isArray(value)) {
      out += `${indent}"${escape(name)}"\n${indent}{\n`;
      out += writeKeyValues(value, depth + 1);
      out += `${indent}}\n`;
    } else {
      out += `${indent}"${escape(name)}"\t\t"${escape(String(value))}"\n`;
    }
  }
  return out;
}

function escape(text) {
  return text.replace(/\\/g, '\\\\').replace(/"/g, '\\"');
}

export function getPath(node, path) {
  let current = node;
  for (const segment of path) {
    if (!Array.isArray(current)) return undefined;
    const next = current.find(([key]) => key.toLowerCase() === segment.toLowerCase())?.[1];
    if (next === undefined) return undefined;
    current = next;
  }
  return current;
}

export function putPath(node, path, value) {
  let current = node;
  for (let index = 0; index < path.length; index++) {
    const segment = path[index];
  const last = index === path.length - 1;
    let pair = current.find(([key]) => key.toLowerCase() === segment.toLowerCase());
    if (last) {
      if (pair) pair[1] = value;
      else current.push([segment, value]);
      return;
    }
    if (!pair || !Array.isArray(pair[1])) {
      const child = [];
      if (pair) pair[1] = child;
      else {
        current.push([segment, child]);
      }
      current = pair ? pair[1] : child;
    } else current = pair[1];
  }
}

export function removePath(node, path) {
  const parentPath = path.slice(0, -1);
  const leaf = path[path.length - 1];
  const parent = getPath(node, parentPath);
  if (!Array.isArray(parent)) return;
  const index = parent.findIndex(([key]) => key.toLowerCase() === leaf.toLowerCase());
  if (index >= 0) parent.splice(index, 1);
}

export function flattenKeys(node, prefix = '') {
  const result = Object.create(null);
  for (const [name, value] of node) {
    const path = `${prefix}/${name}`.toLowerCase();
    if (Array.isArray(value)) Object.assign(result, flattenKeys(value, path));
    else result[path] = value;
  }
  return result;
}

export function roundTripOk(tree) {
  const text = writeKeyValues(tree);
  const again = parseKeyValues(text);
  return JSON.stringify(again) === JSON.stringify(tree);
}

export function launchOptionsPath() {
  return ['UserLocalConfigStore', 'Software', 'Valve', 'Steam', 'apps', steamAppId, 'LaunchOptions'];
}

export function steamInputPath() {
  return ['UserLocalConfigStore', 'apps', steamAppId, 'UseSteamControllerConfig'];
}