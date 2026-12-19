#!/usr/bin/env node
/**
 * Inventory JA-slot vs EN-slot datcl64 redirect pairs from a pristine GGPK.
 * Usage: runtime/node scripts/inventory-tables.mjs [path-to-Content.ggpk]
 */
import { closeSync, constants, fstatSync, openSync, readSync, readFileSync, existsSync, readdirSync } from 'node:fs';
import { join, basename } from 'node:path';
import { homedir } from 'node:os';
import { decompressUnsafe } from '../lib/ooz-wasm/index.js';

const dir = join(homedir(), 'Library/Application Support/Path of Exile 2');
function pickGgpk() {
  if (process.argv[2]) return process.argv[2];
  const receipts = readdirSync(dir).filter(n => /^Content\.ggpk\.before-zh-Hant-.+\.json$/.test(n));
  for (const name of receipts.sort().reverse()) {
    const receipt = JSON.parse(readFileSync(join(dir, name), 'utf8'));
    const orig = join(dir, receipt.original?.name ?? '');
    if (existsSync(orig)) {
      console.error(`using original backup from ${name} (patchMode=${receipt.patchMode})`);
      return orig;
    }
  }
  return join(dir, 'Content.ggpk');
}

let pack, packLength;
function readPack(length, offset) {
  const data = Buffer.allocUnsafe(length);
  if (readSync(pack, data, 0, length, offset) !== length) throw new Error(`short read @${offset}`);
  return data;
}
function readRecord(offset) {
  const header = readPack(16, offset);
  const kind = header.toString('ascii', 4, 8);
  const nameLength = header.readUInt32LE(8);
  const nameStart = offset + (kind === 'PDIR' ? 48 : 44);
  const nameBytes = readPack(nameLength * 4, nameStart);
  const name = String.fromCodePoint(...Array.from({ length: nameLength - 1 }, (_, i) => nameBytes.readUInt32LE(i * 4)));
  const dataOffset = nameStart + nameBytes.length;
  const dataEnd = offset + header.readUInt32LE(0);
  const childCount = kind === 'PDIR' ? header.readUInt32LE(12) : 0;
  return { kind, name, offset, dataOffset, dataLength: dataEnd - dataOffset, childCount };
}
function findChild(directory, name) {
  const entries = readPack(directory.childCount * 12, directory.dataOffset);
  for (let i = 0; i < directory.childCount; i++) {
    const candidate = readRecord(Number(entries.readBigUInt64LE(i * 12 + 4)));
    if (candidate.name.toLowerCase() === name.toLowerCase()) return candidate;
  }
  throw new Error(`missing ${name}`);
}
function decodeBundle(read) {
  const header = read(60, 0);
  const fullSize = header.readUInt32LE(0);
  const packedSize = header.readUInt32LE(4);
  const chunkCount = header.readUInt32LE(36);
  const chunkSize = header.readUInt32LE(40);
  const packedStart = 60 + chunkCount * 4;
  const table = read(chunkCount * 4, 60);
  const decoded = Buffer.allocUnsafe(fullSize);
  let input = packedStart, output = 0;
  for (let chunk = 0; chunk < chunkCount; chunk++) {
    const packedChunkSize = table.readUInt32LE(chunk * 4);
    const decodedChunkSize = Math.min(chunkSize, fullSize - output);
    decoded.set(decompressUnsafe(read(packedChunkSize, input), decodedChunkSize), output);
    input += packedChunkSize;
    output += decodedChunkSize;
  }
  return decoded;
}
function parsePaths(data) {
  const paths = [];
  let buildingPrefixes = false;
  let prefixes = [];
  let cursor = 0;
  while (cursor < data.length) {
    const prefixIndex = data.readUInt32LE(cursor);
    cursor += 4;
    if (prefixIndex === 0) {
      buildingPrefixes = !buildingPrefixes;
      if (buildingPrefixes) prefixes = [];
      continue;
    }
    const end = data.indexOf(0, cursor);
    if (end === -1) throw new Error('Unterminated path');
    const path = (prefixes[prefixIndex - 1] ?? '') + data.toString('utf8', cursor, end);
    (buildingPrefixes ? prefixes : paths).push(path);
    cursor = end + 1;
  }
  return paths;
}

const ggpk = pickGgpk();
pack = openSync(ggpk, constants.O_RDONLY);
packLength = Number(fstatSync(pack).size);
try {
  const header = readPack(28, 0);
  const root = readRecord(Number(header.readBigUInt64LE(12)));
  const bundleFolder = findChild(root, 'Bundles2');
  const indexRecord = findChild(bundleFolder, '_.index.bin');
  const raw = decodeBundle((l, o) => readPack(l, indexRecord.dataOffset + o));
  let cursor = 0;
  const readCount = () => { const c = raw.readUInt32LE(cursor); cursor += 4; return c; };
  const take = (n) => { const b = raw.subarray(cursor, cursor + n); cursor += n; return b; };
  const bundleCount = readCount();
  for (let i = 0; i < bundleCount; i++) { take(readCount()); readCount(); }
  take(readCount() * 20); // files
  const directoryCount = readCount();
  const directories = take(directoryCount * 20);
  const paths = decodeBundle((l, o) => raw.subarray(cursor + o, cursor + o + l));

  const japanese = new Set();
  const traditional = new Set();
  const available = new Set();
  for (let c = 0; c < directories.length; c += 20) {
    const start = directories.readUInt32LE(c + 8);
    const size = directories.readUInt32LE(c + 12);
    for (const name of parsePaths(paths.subarray(start, start + size))) {
      const path = name.toLowerCase();
      if (!path.endsWith('.datcl64') && !/\.dds(?:\.header)?$/.test(path)) continue;
      if (!path.startsWith('data/') && !path.endsWith('.datcl64') && !/\.dds/.test(path)) continue;
      const isTable = path.endsWith('.datcl64');
      const isImage = /\.dds(?:\.header)?$/.test(path);
      if (!isTable && !isImage) continue;
      if (/(^|\/)traditional chinese(?=\/)/.test(path) || path.includes('/traditional chinese/')) {
        traditional.add(path);
      } else if (/(^|\/)japanese(?=\/)/.test(path) || path.includes('/japanese/')) {
        japanese.add(path);
        available.add(path);
      } else {
        available.add(path);
      }
    }
  }

  const localeFolder = /(^|\/)(japanese|traditional chinese)(?=\/)/;
  const jaTablePairs = [];
  for (const path of [...japanese].sort()) {
    if (!path.endsWith('.datcl64')) continue;
    const source = path.replace(localeFolder, '$1traditional chinese');
    if (traditional.has(source)) jaTablePairs.push({ target: path, source, base: basename(path) });
  }

  const traditionalFolder = '/traditional chinese/';
  const enTablePairs = [];
  for (const source of [...traditional].sort()) {
    if (!source.endsWith('.datcl64')) continue;
    const target = source.replace(traditionalFolder, '/');
    if (available.has(target)) enTablePairs.push({ target, source, base: basename(target) });
  }

  const classify = (base) => {
    const n = base.replace(/\.datcl64$/, '');
    if (['baseitemtypes', 'itemclasses', 'mods', 'words'].includes(n)) return 'FILTER_CRITICAL';
    if (['uniquenames', 'uniqueitems', 'itemisedvisualeffect', 'flavourtext', 'itemcreationtemplate'].includes(n)) {
      return 'FILTER_LIKELY';
    }
    if (n.startsWith('clientstrings') || n.includes('clientstring')) return 'UI';
    if (['quest', 'questtrackergroup', 'queststates', 'mappins', 'worldareas',
      'completionnotifications', 'endgamemapobjectives', 'endgamemaps',
      'activeskills', 'passiveskills', 'ascendancy'].includes(n)) return 'UI';
    if (n.includes('mod') || n.includes('stat') || n.includes('affix')) return 'FILTER_LIKELY';
    return 'OTHER';
  };

  console.log(`# Inventory from ${ggpk}`);
  console.log(`# Japanese-slot table redirects: ${jaTablePairs.length}`);
  console.log(`# English-slot table redirects: ${enTablePairs.length}`);
  console.log('');
  console.log('## Japanese-slot tables');
  for (const p of jaTablePairs) console.log(`${classify(p.base).padEnd(16)} ${p.base.padEnd(48)} ${p.target}`);
  console.log('');
  console.log('## English-slot tables');
  for (const p of enTablePairs) console.log(`${classify(p.base).padEnd(16)} ${p.base.padEnd(48)} ${p.target}`);

  const jaBases = new Set(jaTablePairs.map(p => p.base));
  const enBases = new Set(enTablePairs.map(p => p.base));
  console.log('\n## Only English-slot');
  for (const b of [...enBases].sort()) if (!jaBases.has(b)) console.log(`${classify(b).padEnd(16)} ${b}`);
  console.log('\n## Only Japanese-slot');
  for (const b of [...jaBases].sort()) if (!enBases.has(b)) console.log(`${classify(b).padEnd(16)} ${b}`);

  const byClass = {};
  for (const p of enTablePairs) {
    const c = classify(p.base);
    (byClass[c] ??= []).push(p.base);
  }
  console.log('\n## English-slot by class');
  for (const [c, list] of Object.entries(byClass).sort()) {
    console.log(`### ${c} (${list.length})`);
    for (const b of list.sort()) console.log(`- ${b}`);
  }
} finally {
  closeSync(pack);
}
