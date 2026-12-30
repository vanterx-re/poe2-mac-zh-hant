import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { closeSync, constants, existsSync, fstatSync, fsyncSync, lstatSync, mkdtempSync, openSync,
  readdirSync, readFileSync, readSync, realpathSync, renameSync, rmdirSync, unlinkSync, writeSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { decompressUnsafe } from './lib/ooz-wasm/index.js';
import { putTraditionalChineseInSegment } from './lib/csd.mjs';
import { effectCategories, effectCategory, effectsVersion, isFloorEffect, reducePet, simplifySharedFireFloor } from './lib/effects.mjs';
import { addChineseFonts, chineseFont, japaneseFontVersion, japaneseUISettings } from './lib/fonts.mjs';
import { additionalOptionsFor } from './lib/additional-effects.mjs';
import { collectCustomEffects, customEffectOptions, customEffectsVersion, isPlayerSkill,
  parseCustomEffects, transformCustomEffect } from './lib/custom-effects.mjs';
import { diagnoseSteam, findSteamInstalls, looksLikeSteam, openLooseStorage, runSteam, steamGameApp } from './lib/steam.mjs';
import { disableControllerSupport, enableControllerSupport } from './lib/controller/runtime.mjs';
import { launchStandaloneWithOptionalController } from './lib/controller/launch-standalone.mjs';

const gameApp = 'Path of Exile 2.app';
const defaultGameDirectory = join(homedir(), 'Library/Application Support/Path of Exile 2');
const fileOperations = fileURLToPath(new URL('./lib/ggpk-fileops', import.meta.url));
const stagingPrefix = '.poe2-zh-Hant-';
const indexFile = '_.index.bin';
const backupPrefix = 'Content.ggpk.before-zh-Hant-';
// <prefix><build>-<mkdtemp suffix>, optionally followed by the localized copy or receipt extension.
// The build part excludes hyphens here although readBuild allows them. Otherwise a copy the user
// renamed to <backup>-backup would read as a backup of build "<build>-<suffix>" and be cleaned up.
const backupFile = /^Content\.ggpk\.before-zh-Hant-[A-Za-z0-9][A-Za-z0-9._]{0,63}-[A-Za-z0-9]{6}(?:\.zh-Hant|\.json)?$/;
const localeCode = /^[a-z]{2}(?:-[a-z0-9]{2,8}){0,2}$/i;

const traditionalFolder = '/traditional chinese/';
const localeFolder = /(^|\/)(japanese|traditional chinese)(?=\/)/;
const stableStringIds = new Set([
  'baseitemtypes', 'passiveskills', 'mods', 'itemclasses', 'clientstrings', 'clientstrings2',
  'activeskills', 'ascendancy', 'quest', 'questtrackergroup', 'mappins',
  'completionnotifications', 'worldareas', 'endgamemapobjectives',
].map(name => name + '.datcl64'));
// NeverSink / FilterBlade English matchers: BaseType, Class, HasExplicitMod, unique Words.
// Old 1.0.3-filter-safe omitted mods → HasExplicitMod broke; these four must stay English on en-US.
const preserveEnglishForFilters = new Set([
  'baseitemtypes.datcl64',
  'itemclasses.datcl64',
  'mods.datcl64',
  'words.datcl64',
]);
// PlayerClass in monster definitions looks up the English Name field of Characters.
// The Traditional Chinese table translates that field (for example, Sorceress -> 女術者).
const charactersTable = 'data/balance/characters.datcl64';
const questRowKeys = new Map([
  ['queststates.datcl64', [[0, 20]]], // Quest reference and state order.
  ['endgamemaps.datcl64', [[0, 16]]], // Unique WorldAreas reference.
]);

const patchModes = {
  'english-slot-filter-safe': {
    playLocale: 'en-US',
    csdLocale: null, // overwrite default / English CSD segment
    slot: 'english',
    label: '英文槽（篩選器安全）',
  },
  'japanese-slot': {
    playLocale: 'ja-JP',
    csdLocale: 'Japanese',
    slot: 'japanese',
    label: '日文槽',
  },
};
const defaultPatchMode = 'english-slot-filter-safe';
let patchMode = defaultPatchMode;
let playLocale = patchModes[patchMode].playLocale;
let csdLocale = patchModes[patchMode].csdLocale;
let optimizeEffects = false;
let customEffects = null;
let pendingSwitch;

function configurePatchMode(name) {
  if (!patchModes[name]) {
    throw new Error(`未知模式 ${name}（可用：${Object.keys(patchModes).join(', ')}）`);
  }
  patchMode = name;
  playLocale = patchModes[name].playLocale;
  csdLocale = patchModes[name].csdLocale;
}

// All archive reads are synchronous. One handle is active at a time.
let pack;
let packLength;
// Set while reading the loose Bundles2 files of the Steam edition.
let loose;

// A string is a GGPK path; an object describes loose Steam files.
function withArchive(path, inspect) {
  if (pack !== undefined || loose !== undefined) throw new Error('A GGPK file is already open');
  if (typeof path === 'object') {
    loose = openLooseStorage(path, { decode: decodeBundle, parse: readIndex, rawBlock: rawOodleBlock });
    try {
      return inspect(loose.revision);
    } finally {
      loose.close();
      loose = undefined;
    }
  }
  const handle = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW);
  try {
    const revision = fstatSync(handle, { bigint: true });
    if (!revision.isFile() || revision.size > BigInt(Number.MAX_SAFE_INTEGER)) {
      throw new Error(`不支援的 GGPK 檔案 ${path}`);
    }
    pack = handle;
    packLength = Number(revision.size);
    try {
      return inspect(revision);
    } catch (error) {
      if (error instanceof Error && error.message.startsWith('Invalid GGPK directory digest for ')) {
        error.message += `\n有問題的檔案：${path}`;
      }
      throw error;
    }
  } finally {
    closeSync(handle);
    pack = undefined;
    packLength = undefined;
  }
}

function readPack(length, offset) {
  if (loose) return loose.read(length, offset);
  if (!Number.isSafeInteger(length) || !Number.isSafeInteger(offset) || length < 0 || offset < 0 || offset + length > packLength) {
    throw new Error(`GGPK record is outside the archive at offset ${offset}`);
  }
  const data = Buffer.allocUnsafe(length);
  if (readSync(pack, data, 0, length, offset) !== length) {
    throw new Error(`Short GGPK read at offset ${offset}`);
  }
  return data;
}

function readRecord(offset) {
  const header = readPack(16, offset);
  const kind = header.toString('ascii', 4, 8);
  const nameLength = header.readUInt32LE(8);
  if (!['PDIR', 'FILE'].includes(kind) || nameLength < 1 || nameLength > 1000) {
    throw new Error(`Invalid GGPK record at offset ${offset}`);
  }
  const nameStart = offset + (kind === 'PDIR' ? 48 : 44);
  const nameBytes = readPack(nameLength * 4, nameStart);
  if (nameBytes.readUInt32LE(nameBytes.length - 4) !== 0) throw new Error('Unterminated GGPK record name');
  const name = String.fromCodePoint(...Array.from({ length: nameLength - 1 }, (_, index) => nameBytes.readUInt32LE(index * 4)));
  const dataOffset = nameStart + nameBytes.length;
  const dataEnd = offset + header.readUInt32LE(0);
  const childCount = kind === 'PDIR' ? header.readUInt32LE(12) : 0;
  if (dataEnd < dataOffset || dataEnd > packLength || childCount * 12 > dataEnd - dataOffset) {
    throw new Error(`Invalid GGPK record size for ${name}`);
  }
  return {
    kind,
    name,
    offset,
    dataOffset,
    dataLength: dataEnd - dataOffset,
    childCount,
  };
}

function findChild(directory, name) {
  if (directory.kind !== 'PDIR') throw new Error(`Expected a GGPK directory at ${directory.name}`);
  const entries = readPack(directory.childCount * 12, directory.dataOffset);
  for (let index = 0; index < directory.childCount; index++) {
    const candidate = readRecord(Number(entries.readBigUInt64LE(index * 12 + 4)));
    if (candidate.name.toLowerCase() === name.toLowerCase()) {
      return { ...candidate, linkOffset: directory.dataOffset + index * 12 + 4 };
    }
  }
  throw new Error(`Could not find ${name} within ${directory.name}`);
}

function decodeBundle(read) {
  const header = read(60, 0);
  const fullSize = header.readUInt32LE(0);
  const packedSize = header.readUInt32LE(4);
  const chunkCount = header.readUInt32LE(36);
  const chunkSize = header.readUInt32LE(40);
  const packedStart = 60 + chunkCount * 4;
  if (chunkSize === 0 || chunkCount !== Math.ceil(fullSize / chunkSize) || packedStart !== 12 + header.readUInt32LE(8)) {
    throw new Error('Invalid bundle chunk table');
  }
  const table = read(chunkCount * 4, 60);

  const decoded = Buffer.allocUnsafe(fullSize);
  let input = packedStart;
  let output = 0;
  for (let chunk = 0; chunk < chunkCount; chunk++) {
    const packedChunkSize = table.readUInt32LE(chunk * 4);
    const decodedChunkSize = Math.min(chunkSize, fullSize - output);
    if (packedChunkSize < 2 || input + packedChunkSize > packedSize + packedStart) {
      throw new Error('Invalid compressed chunk size');
    }
    const compressed = read(packedChunkSize, input);
    decoded.set(decompressUnsafe(compressed, decodedChunkSize), output);
    input += packedChunkSize;
    output += decodedChunkSize;
  }
  if (input !== packedSize + packedStart || output !== fullSize) throw new Error('Mismatched bundle size');
  return decoded;
}

function readIndex(data) {
  let cursor = 0;
  function readCount() {
    const count = data.readUInt32LE(cursor);
    cursor += 4;
    return count;
  }
  function take(length) {
    if (cursor + length > data.length) throw new Error('Truncated GGPK bundle index');
    const bytes = data.subarray(cursor, cursor + length);
    cursor += length;
    return bytes;
  }
  const bundleCount = readCount();
  const bundles = [];
  for (let index = 0; index < bundleCount; index++) {
    const length = readCount();
    const name = take(length).toString('utf8');
    const sizeOffset = cursor;
    bundles.push({ name, size: readCount(), sizeOffset });
  }
  const fileCount = readCount();
  const files = take(fileCount * 20);
  const directoryCount = readCount();
  const directories = take(directoryCount * 20);
  const paths = decodeBundle((length, offset) => {
    if (cursor + offset + length > data.length) throw new Error('Truncated GGPK path bundle');
    return data.subarray(cursor + offset, cursor + offset + length);
  });
  return { bundles, files, directories, paths };
}

function indexedRoot() {
  const header = readPack(28, 0);
  if (header.toString('ascii', 4, 8) !== 'GGPK' || header.readUInt32LE(8) !== 4) {
    throw new Error('Expected GGPK v4');
  }
  const root = readRecord(Number(header.readBigUInt64LE(12)));
  const bundleFolder = findChild(root, 'Bundles2');
  const indexRecord = findChild(bundleFolder, indexFile);
  if (indexRecord.kind !== 'FILE') throw new Error('Expected a GGPK bundle index record');
  verifyDirectory(root);
  verifyDirectory(bundleFolder);
  verifyPayloadDigest(indexRecord);
  return { root, bundleFolder, indexRecord };
}

function loadIndex() {
  if (loose) return loose.loadIndex();
  const records = indexedRoot();
  const raw = decodeRecord(records.indexRecord);
  return { ...records, raw, ...readIndex(raw) };
}

function decodeRecord(record) {
  if (record.kind !== 'FILE') throw new Error(`Expected a GGPK file at ${record.name}`);
  return decodeBundle((length, offset) => {
    if (offset + length > record.dataLength) throw new Error(`Truncated GGPK file ${record.name}`);
    return readPack(length, record.dataOffset + offset);
  });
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

function murmurPath(path) {
  const bytes = Buffer.from(path.toLowerCase());
  const multiplier = 0xc6a4a7935bd1e995n;
  const multiply = value => BigInt.asUintN(64, value * multiplier);
  let hash = 0x1337b33fn ^ multiply(BigInt(bytes.length));
  let cursor = 0;
  for (; cursor + 8 <= bytes.length; cursor += 8) {
    let word = multiply(bytes.readBigUInt64LE(cursor));
    word = multiply(word ^ (word >> 47n));
    hash = multiply(hash ^ word);
  }
  if (cursor < bytes.length) {
    let tail = 0n;
    for (let shift = 0n; cursor < bytes.length; cursor++, shift += 8n) {
      tail |= BigInt(bytes[cursor]) << shift;
    }
    hash = multiply(hash ^ tail);
  }
  hash = multiply(hash ^ (hash >> 47n));
  return hash ^ (hash >> 47n);
}

function lookupPackedBundle(index, bundleNumber) {
  if (loose) return loose.lookup(index, bundleNumber);
  const bundle = index.bundles[bundleNumber];
  if (!bundle) throw new Error(`Invalid index bundle number ${bundleNumber}`);
  const components = `${bundle.name}.bundle.bin`.split('/');
  const parents = [index.root, index.bundleFolder];
  for (const component of components.slice(0, -1)) parents.push(findChild(parents.at(-1), component));
  return { bundle, parents, record: findChild(parents.at(-1), components.at(-1)) };
}

function readIndexedAsset(index, cursor, cache) {
  const { files } = index;
  const number = files.readUInt32LE(cursor + 8);
  const bundle = index.bundles[number];
  if (!bundle) throw new Error(`Invalid index bundle number ${number}`);
  const offset = files.readUInt32LE(cursor + 12);
  const size = files.readUInt32LE(cursor + 16);
  let payload = cache.get(number);
  if (!payload) {
    const { record } = lookupPackedBundle(index, number);
    verifyPayloadDigest(record);
    payload = decodeRecord(record);
    if (cache.size >= 4) cache.delete(cache.keys().next().value);
    cache.set(number, payload);
  }
  if (payload.length !== bundle.size || offset + size > payload.length) {
    throw new Error(`Asset range outside bundle at index offset ${cursor}`);
  }
  return payload.subarray(offset, offset + size);
}

function rawOodleBlock(bytes, codec) {
  const block = Buffer.allocUnsafe(bytes.length + 2);
  block[0] = 0xcc;
  block[1] = codec;
  bytes.copy(block, 2);
  if (!bytes.equals(decompressUnsafe(block, bytes.length))) throw new Error('Raw Oodle round-trip failed');
  return block;
}

function encodeUpdatedIndex(index, changedChunks) {
  const record = index.indexRecord;
  const oldHeader = readPack(60, record.dataOffset);
  const chunkCount = oldHeader.readUInt32LE(36);
  const chunkSize = oldHeader.readUInt32LE(40);
  const oldSizes = readPack(chunkCount * 4, record.dataOffset + 60);
  const newSizes = Buffer.alloc(oldSizes.length);
  const oldHash = createHash('sha256').update(oldHeader).update(oldSizes);
  let offset = record.dataOffset + oldHeader.readUInt32LE(8) + 12;
  let newSize = 0;
  const blocks = [];
  for (let chunk = 0; chunk < chunkCount; chunk++) {
    const compressed = readPack(oldSizes.readUInt32LE(chunk * 4), offset);
    oldHash.update(compressed);
    offset += compressed.length;
    let block = compressed;
    if (changedChunks.has(chunk)) {
      const rawChunk = index.raw.subarray(chunk * chunkSize, (chunk + 1) * chunkSize);
      block = rawOodleBlock(rawChunk, compressed[1] & 0x7f);
    }
    newSizes.writeUInt32LE(block.length, chunk * 4);
    newSize += block.length;
    blocks.push(block);
  }
  if (offset !== record.dataOffset + record.dataLength || !oldHash.digest().equals(readPack(32, record.offset + 12))) {
    throw new Error('Existing index payload does not match the GGPK file record');
  }
  const newHeader = Buffer.from(oldHeader);
  newHeader.writeUInt32LE(newSize, 4);
  newHeader.writeBigUInt64LE(BigInt(newSize), 28);
  return [newHeader, newSizes, ...blocks];
}

function storedDigest(record) {
  if (loose) return record.kind === 'FILE' ? loose.digest(record) : Buffer.alloc(32);
  return readPack(32, record.offset + (record.kind === 'PDIR' ? 16 : 12));
}

function directoryDigest(directory, changes = new Map()) {
  const hash = createHash('sha256');
  const entries = readPack(directory.childCount * 12, directory.dataOffset);
  for (let index = 0; index < directory.childCount; index++) {
    const offset = Number(entries.readBigUInt64LE(index * 12 + 4));
    hash.update(changes.get(offset) ?? storedDigest(readRecord(offset)));
  }
  return hash.digest();
}

function verifyDirectory(directory) {
  if (loose) return;
  if (!directoryDigest(directory).equals(storedDigest(directory))) {
    throw new Error(`Invalid GGPK directory digest for ${directory.name || '(root)'}`);
  }
}

function appendBundleContents(record, originalSize, additions) {
  if (loose) {
    const size = additions.reduce((sum, part) => sum + part.length, originalSize);
    return { size, segments: additions };
  }
  const header = readPack(60, record.dataOffset);
  const chunkCount = header.readUInt32LE(36);
  const chunkSize = header.readUInt32LE(40);
  const table = readPack(chunkCount * 4, record.dataOffset + 60);
  const originalPayloadOffset = 60 + table.length;
  if (header.readUInt32LE(0) !== originalSize || chunkCount !== Math.ceil(originalSize / chunkSize) ||
      12 + header.readUInt32LE(8) !== originalPayloadOffset) {
    throw new Error(`Invalid source bundle ${record.name}`);
  }
  const hash = createHash('sha256').update(header).update(table);
  const blocks = [];
  let offset = record.dataOffset + originalPayloadOffset;
  let tail = Buffer.alloc(0);
  let codec = null;
  for (let chunk = 0; chunk < chunkCount; chunk++) {
    const block = readPack(table.readUInt32LE(chunk * 4), offset);
    const chunkLength = Math.min(chunkSize, originalSize - chunk * chunkSize);
    codec ??= block[1] & 0x7f;
    hash.update(block);
    if (chunkLength === chunkSize) blocks.push(block);
    else tail = Buffer.from(decompressUnsafe(block, chunkLength));
    offset += block.length;
  }
  if (offset !== record.dataOffset + record.dataLength || !hash.digest().equals(storedDigest(record)) || codec === null) {
    throw new Error(`Unverified source bundle ${record.name}`);
  }

  const added = Buffer.concat([tail, ...additions]);
  for (let start = 0; start < added.length; start += chunkSize) {
    blocks.push(rawOodleBlock(added.subarray(start, start + chunkSize), codec));
  }
  const newSize = originalSize + added.length - tail.length;
  const newTable = Buffer.alloc(blocks.length * 4);
  let compressedSize = 0;
  for (const [chunk, block] of blocks.entries()) {
    newTable.writeUInt32LE(block.length, chunk * 4);
    compressedSize += block.length;
  }
  if (blocks.length !== Math.ceil(newSize / chunkSize)) throw new Error('Rebuilt bundle chunk count mismatch');
  header.writeUInt32LE(newSize, 0);
  header.writeUInt32LE(compressedSize, 4);
  header.writeUInt32LE(48 + newTable.length, 8);
  header.writeBigUInt64LE(BigInt(newSize), 20);
  header.writeBigUInt64LE(BigInt(compressedSize), 28);
  header.writeUInt32LE(blocks.length, 36);
  return { size: newSize, segments: [header, newTable, ...blocks] };
}

function tableLayout(asset) {
  const rows = asset.readUInt32LE(0);
  const separator = asset.indexOf(Buffer.alloc(8, 0xbb), 4);
  const rowBytes = rows === 0 ? 0 : (separator - 4) / rows;
  if (separator < 4 || !Number.isInteger(rowBytes) || rowBytes < 0) throw new Error('Invalid DATCL64 row layout');
  return { rows, separator, rowBytes };
}

function tableString(asset, row, layout, column = 0) {
  if (column + 8 > layout.rowBytes) return null;
  const value = asset.readBigUInt64LE(4 + row * layout.rowBytes + column);
  if (value > BigInt(asset.length - layout.separator - 4)) return null;
  let offset = layout.separator + Number(value);
  const letters = [];
  while (offset + 4 <= asset.length && letters.length <= 240) {
    const code = asset.readUInt32LE(offset);
    if (code === 0) return letters.join('');
    if (code < 0x20 || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) return null;
    letters.push(String.fromCodePoint(code));
    offset += 4;
  }
  return null;
}

function compatibleTable(name, source, translated) {
  const before = tableLayout(source);
  const after = tableLayout(translated);
  if (before.rows !== after.rows || before.rowBytes !== after.rowBytes) return false;
  const fixedKeys = questRowKeys.get(name);
  if (!fixedKeys && !stableStringIds.has(name)) return true;
  let sharedKeys = 0;
  if (before.rows > 0 && fixedKeys?.some(([, end]) => end > before.rowBytes)) return false;
  for (let row = 0; row < before.rows; row++) {
    if (fixedKeys) {
      const offset = 4 + row * before.rowBytes;
      const matches = fixedKeys.every(([start, end]) =>
        source.subarray(offset + start, offset + end).equals(translated.subarray(offset + start, offset + end)));
      if (!matches) return false;
      sharedKeys++;
      continue;
    }
    const originalKey = tableString(source, row, before);
    if (!originalKey || !/^[A-Za-z][A-Za-z0-9_./:-]+$/.test(originalKey)) continue;
    const translatedKey = tableString(translated, row, after);
    if (originalKey !== translatedKey) return false;
    sharedKeys++;
  }
  if (before.rows > 0 && sharedKeys === 0) return false;
  if (name === 'queststates.datcl64') verifyQuestFlags(source, translated, before);
  return true;
}

function verifyQuestFlags(original, localized, layout) {
  if (layout.rows > 0 && layout.rowBytes < 52) throw new Error('Invalid quest state flag columns');
  function flags(asset, field) {
    const count = asset.readBigUInt64LE(field);
    if (count === 0n) return Buffer.alloc(0);
    const offset = asset.readBigUInt64LE(field + 8) + BigInt(layout.separator);
    const end = offset + count * 16n;
    if (offset < BigInt(layout.separator + 8) || end > BigInt(asset.length)) {
      throw new Error('Quest flag list outside its data table');
    }
    return asset.subarray(Number(offset), Number(end));
  }
  for (let row = 0; row < layout.rows; row++) {
    const offset = 4 + row * layout.rowBytes;
    for (const column of [20, 36]) {
      if (!flags(original, offset + column).equals(flags(localized, offset + column))) {
        throw new Error(`Quest state flags differ in row ${row}`);
      }
    }
  }
}

function verifyPayloadDigest(record) {
  if (loose) return loose.checkHeader(record);
  const digest = createHash('sha256');
  for (let offset = 0; offset < record.dataLength; offset += 1024 * 1024) {
    digest.update(readPack(Math.min(record.dataLength - offset, 1024 * 1024), record.dataOffset + offset));
  }
  if (!digest.digest().equals(storedDigest(record))) throw new Error(`Bad payload SHA-256 for ${record.name}`);
}

function localizedPaths(index) {
  if (patchModes[patchMode].slot === 'japanese') return localizedPathsJapanese(index);
  return localizedPathsEnglishFilterSafe(index);
}

function localizedPathsEnglishFilterSafe(index) {
  const available = new Set();
  const traditional = new Set();
  const descriptions = new Set();
  for (let cursor = 0; cursor < index.directories.length; cursor += 20) {
    const start = index.directories.readUInt32LE(cursor + 8);
    const size = index.directories.readUInt32LE(cursor + 12);
    if (start + size > index.paths.length) throw new Error('Invalid GGPK path table range');
    for (const name of parsePaths(index.paths.subarray(start, start + size))) {
      const path = name.toLowerCase();
      if (/^data\/statdescriptions\/.+\.csd$/.test(path)) descriptions.add(path);
      const isTable = path.startsWith('data/') && path.endsWith('.datcl64');
      const isImage = /\.dds(?:\.header)?$/.test(path);
      if (!isTable && !isImage) continue;
      (path.includes(traditionalFolder) ? traditional : available).add(path);
    }
  }
  const pairs = [];
  const filterPreserved = [];
  let unmatched = 0;
  for (const source of [...traditional].sort()) {
    const target = source.replace(traditionalFolder, '/');
    const isTable = source.endsWith('.datcl64');
    const sourceImage = source.replace(/\.header$/, '');
    const targetImage = target.replace(/\.header$/, '');
    if (!isTable) {
      // Limit image coverage to assets already paired by the Japanese patch.
      const japaneseImage = sourceImage.replace(traditionalFolder, '/japanese/');
      if (!traditional.has(sourceImage) || !available.has(japaneseImage) ||
          traditional.has(`${sourceImage}.header`) !== available.has(`${japaneseImage}.header`)) continue;
    }
    const completeImage = available.has(targetImage) &&
      traditional.has(`${sourceImage}.header`) === available.has(`${targetImage}.header`);
    if (!available.has(target) || (!isTable && !completeImage)) {
      unmatched++;
      continue;
    }
    if (isTable && target === charactersTable) continue;
    // Leave English BaseType / Class / mods / Words untouched for loot filters + EN trade names.
    if (isTable && preserveEnglishForFilters.has(basename(target))) {
      filterPreserved.push(target);
      continue;
    }
    pairs.push({ target, source, isTable });
  }
  if (!pairs.some(pair => pair.isTable) || descriptions.size === 0) {
    throw new Error('找不到可配對的 Mac 英文與繁中資料表或共用說明檔');
  }
  return { pairs, descriptions: [...descriptions].sort(), unmatched, filterPreserved };
}

function localizedPathsJapanese(index) {
  const japanese = new Set();
  const traditional = new Set();
  const descriptions = new Set();
  for (let cursor = 0; cursor < index.directories.length; cursor += 20) {
    const start = index.directories.readUInt32LE(cursor + 8);
    const size = index.directories.readUInt32LE(cursor + 12);
    if (start + size > index.paths.length) throw new Error('Invalid GGPK path table range');
    for (const name of parsePaths(index.paths.subarray(start, start + size))) {
      const path = name.toLowerCase();
      if (/^data\/statdescriptions\/.+\.csd$/.test(path)) descriptions.add(path);
      const match = localeFolder.exec(path);
      if (!match || !/\.(?:datcl64|dds|dds\.header)$/.test(path)) continue;
      (match[2] === 'japanese' ? japanese : traditional).add(path);
    }
  }
  const pairs = [];
  let unmatched = 0;
  for (const path of [...japanese].sort()) {
    const source = path.replace(localeFolder, '$1traditional chinese');
    const isTable = path.endsWith('.datcl64');
    const previousImage = path.replace(/\.header$/, '');
    const translatedImage = source.replace(/\.header$/, '');
    const imageHasMatchingParts = japanese.has(previousImage) && traditional.has(translatedImage) &&
      japanese.has(`${previousImage}.header`) === traditional.has(`${translatedImage}.header`);
    if (!traditional.has(source) || (!isTable && !imageHasMatchingParts)) {
      unmatched++;
      continue;
    }
    pairs.push({ target: path, source, isTable });
  }
  if (!pairs.some(pair => pair.isTable) || descriptions.size === 0) {
    throw new Error('找不到可配對的 Mac 日文與繁中資料表或共用說明檔');
  }
  // Japanese slot never touches English tables, so filter preservation is implicit.
  return { pairs, descriptions: [...descriptions].sort(), unmatched, filterPreserved: [] };
}

function utf32leNeedle(text) {
  const codes = [...text];
  const needle = Buffer.allocUnsafe(codes.length * 4);
  for (let i = 0; i < codes.length; i++) needle.writeUInt32LE(codes[i].codePointAt(0), i * 4);
  return needle;
}

function assetHasText(asset, text) {
  return asset.includes(utf32leNeedle(text));
}

function pointerSlice(index, offset) {
  return index.files.subarray(offset + 8, offset + 20);
}

function verifyFilterSafety(index, filterPreserved) {
  if (patchModes[patchMode].slot !== 'english') {
    return {
      ok: true,
      notes: [
        '日文槽模式：英文名表完全未重導（篩選器／市集語系依 ja-JP）',
        '日文物品、類別、詞綴與傳奇名稱使用繁中',
      ],
    };
  }
  const notes = [];
  const required = [...preserveEnglishForFilters].map(name => `data/balance/${name}`);
  const uiSamples = ['data/balance/clientstrings.datcl64', 'data/balance/traditional chinese/clientstrings.datcl64'];
  const probe = [
    ...required,
    ...required.map(path => path.replace('data/balance/', 'data/balance/traditional chinese/')),
    ...uiSamples,
  ];
  const locations = locateAssets(index, probe, false);
  for (const englishPath of required) {
    const en = locations.get(englishPath);
    const tc = locations.get(englishPath.replace('data/balance/', 'data/balance/traditional chinese/'));
    if (en === undefined || tc === undefined) {
      throw new Error(`篩選器安全檢查找不到 ${englishPath}`);
    }
    if (pointerSlice(index, en).equals(pointerSlice(index, tc))) {
      throw new Error(`篩選器關鍵表已被重導成繁中：${englishPath}`);
    }
    if (!filterPreserved.includes(englishPath)) {
      throw new Error(`篩選器關鍵表未列入保留清單：${englishPath}`);
    }
  }
  const payloads = new Map();
  const baseEn = readIndexedAsset(index, locations.get('data/balance/baseitemtypes.datcl64'), payloads);
  const modsEn = readIndexedAsset(index, locations.get('data/balance/mods.datcl64'), payloads);
  if (!assetHasText(baseEn, 'Divine Orb')) {
    throw new Error('英文 baseitemtypes 缺少 Divine Orb（名表可能已非英文）');
  }
  notes.push('英文 baseitemtypes 仍含 Divine Orb');
  for (const sample of ["Hellion's", 'Merciless', 'Divine']) {
    if (assetHasText(modsEn, sample)) {
      notes.push(`英文 mods 仍含 ${sample}`);
      break;
    }
  }
  if (!notes.some(n => n.includes('mods'))) {
    // Soft note: mod name pool varies by patch; pointer inequality already proved EN≠TC.
    notes.push('英文 mods 指標 ≠ 繁中（抽樣字串未命中 Hellion\'s／Merciless／Divine）');
  }
  const csEn = locations.get('data/balance/clientstrings.datcl64');
  const csTc = locations.get('data/balance/traditional chinese/clientstrings.datcl64');
  if (csEn !== undefined && csTc !== undefined) {
    const redirected = pointerSlice(index, csEn).equals(pointerSlice(index, csTc));
    notes.push(redirected
      ? 'clientstrings 英文槽已指向繁中（UI 可繁中）'
      : 'clientstrings 尚未重導（套用後應指向繁中）');
  }
  return { ok: true, notes };
}

function charactersRedirected(index) {
  if (patchModes[patchMode].slot !== 'english') return false;
  const translated = charactersTable.replace('data/balance/', 'data/balance/traditional chinese/');
  const locations = locateAssets(index, [charactersTable, translated], false);
  const english = locations.get(charactersTable);
  const chinese = locations.get(translated);
  return english !== undefined && chinese !== undefined &&
    pointerSlice(index, english).equals(pointerSlice(index, chinese));
}

function locateAssets(index, paths, required = true) {
  const wanted = new Map(paths.map(path => [murmurPath(path), path]));
  const locations = new Map();
  for (let cursor = 0; cursor < index.files.length && wanted.size > 0; cursor += 20) {
    const hash = index.files.readBigUInt64LE(cursor);
    const path = wanted.get(hash);
    if (path === undefined) continue;
    wanted.delete(hash);
    locations.set(path, cursor);
    const bundle = index.bundles[index.files.readUInt32LE(cursor + 8)];
    const start = index.files.readUInt32LE(cursor + 12);
    const length = index.files.readUInt32LE(cursor + 16);
    if (!bundle || start + length > bundle.size || length === 0) {
      throw new Error(`Invalid indexed asset range for ${path}`);
    }
  }
  if (required && wanted.size > 0) throw new Error(`這個版本缺少必要資源 ${[...wanted.values()].join(', ')}`);
  return locations;
}

function hasLegacyJapaneseRedirect(index) {
  // Older versions redirected these common tables to the exact Traditional Chinese index range.
  const paths = ['baseitemtypes', 'passiveskills'].map(name =>
    ['', 'japanese/', 'traditional chinese/'].map(locale => `data/balance/${locale}${name}.datcl64`));
  const locations = locateAssets(index, paths.flat(), false);
  return paths.some(group => {
    const offsets = group.map(path => locations.get(path));
    if (offsets.includes(undefined)) return false;
    const [english, japanese, traditional] = offsets.map(offset => index.files.subarray(offset + 8, offset + 20));
    return japanese.equals(traditional) && !english.equals(traditional);
  });
}

function effectPaths(index) {
  const paths = new Set();
  for (let cursor = 0; cursor < index.directories.length; cursor += 20) {
    const start = index.directories.readUInt32LE(cursor + 8);
    const size = index.directories.readUInt32LE(cursor + 12);
    if (start + size > index.paths.length) throw new Error('Invalid GGPK path table range');
    for (const name of parsePaths(index.paths.subarray(start, start + size))) {
      const path = name.toLowerCase();
      if (effectCategory(path)) paths.add(path);
    }
  }
  return [...paths].sort();
}

function visitPartialAssets(index, paths, visit) {
  const locations = locateAssets(index, paths, false);
  const groups = new Map();
  for (const [path, cursor] of locations) {
    const number = index.files.readUInt32LE(cursor + 8);
    if (!groups.has(number)) groups.set(number, []);
    groups.get(number).push({ path, cursor });
  }
  for (const [number, items] of groups) {
    const { bundle, record } = lookupPackedBundle(index, number);
    verifyPayloadDigest(record);
    const header = readPack(60, record.dataOffset);
    const fullSize = header.readUInt32LE(0);
    const count = header.readUInt32LE(36);
    const size = header.readUInt32LE(40);
    if (fullSize !== bundle.size || size === 0 || count !== Math.ceil(fullSize / size) ||
        60 + count * 4 !== 12 + header.readUInt32LE(8)) {
      throw new Error(`Invalid bundle chunk table for ${bundle.name}`);
    }
    const table = readPack(count * 4, record.dataOffset + 60);
    const offsets = [];
    let offset = 60 + count * 4;
    for (let i = 0; i < count; i++) {
      offsets.push(offset);
      offset += table.readUInt32LE(i * 4);
    }
    if (offset !== record.dataLength) throw new Error(`Invalid bundle size for ${bundle.name}`);
    const cache = new Map();
    function chunk(i) {
      if (!cache.has(i)) {
        if (cache.size >= 128) cache.delete(cache.keys().next().value);
        const compressed = readPack(table.readUInt32LE(i * 4), record.dataOffset + offsets[i]);
        cache.set(i, Buffer.from(decompressUnsafe(compressed, Math.min(size, fullSize - i * size))));
      }
      return cache.get(i);
    }
    items.sort((a, b) => index.files.readUInt32LE(a.cursor + 12) - index.files.readUInt32LE(b.cursor + 12));
    for (const { path, cursor } of items) {
      const start = index.files.readUInt32LE(cursor + 12);
      const end = start + index.files.readUInt32LE(cursor + 16);
      const parts = [];
      for (let pos = start; pos < end;) {
        const i = Math.floor(pos / size);
        const stop = Math.min(end, (i + 1) * size);
        parts.push(chunk(i).subarray(pos - i * size, stop - i * size));
        pos = stop;
      }
      visit(path, Buffer.concat(parts));
    }
  }
}

// Some monster visuals reuse player particle files. Preserve those files entirely.
function monsterSharedEffects(index, candidates) {
  const wanted = new Set(candidates);
  const shared = new Set();
  const seen = new Set();
  let queue = [];
  const referenceFile = /\.(ao|epk|ot|act|it|et|trl)$/;
  for (let cursor = 0; cursor < index.directories.length; cursor += 20) {
    const start = index.directories.readUInt32LE(cursor + 8);
    const size = index.directories.readUInt32LE(cursor + 12);
    for (const name of parsePaths(index.paths.subarray(start, start + size))) {
      const path = name.toLowerCase();
      if (/^metadata\/(?:monsters|effects\/spells\/monsters_effects|particles\/monster_effects)\//.test(path) &&
          referenceFile.test(path) && !seen.has(path)) {
        seen.add(path);
        queue.push(path);
      }
    }
  }
  while (queue.length > 0) {
    const next = [];
    visitPartialAssets(index, queue, (path, data) => {
      const text = (data[0] === 0xff && data[1] === 0xfe
        ? data.subarray(2).toString('utf16le')
        : data.toString('utf8')).toLowerCase();
      for (const match of text.matchAll(/metadata[/\\][^"'\r\n]*?\.(?:pet|ao|epk|ot|act|it|et|trl)(?![a-z0-9_])/g)) {
        const ref = match[0].replaceAll('\\', '/');
        if (wanted.has(ref)) shared.add(ref);
        if (referenceFile.test(ref) && !seen.has(ref)) {
          seen.add(ref);
          next.push(ref);
        }
      }
    });
    queue = next;
  }
  return shared;
}

function planArchive(path, prepareChanges, rejectLegacyPatch = false, includeEffects = false, checkCustomEffects = false) {
  return withArchive(path, revision => {
    const index = loadIndex();
    const digest = storedDigest(index.indexRecord).toString('hex');
    const rootDigest = storedDigest(index.root).toString('hex');
    if (rejectLegacyPatch && hasLegacyJapaneseRedirect(index)) {
      if (loose) throw new Error('偵測到其他工具留下的日文覆蓋。請先用該工具還原，或在 Steam 驗證遊戲檔案的完整性後再套用。');
      throw new Error('偵測到舊版日文覆蓋，但缺少可驗證的還原紀錄。請用官方啟動器修復原始 GGPK 後再套用。');
    }
    const { pairs, descriptions, unmatched, filterPreserved } = localizedPaths(index);
    const filterSafety = verifyFilterSafety(index, filterPreserved);
    const locations = locateAssets(index, [...pairs.flatMap(({ source, target }) => [source, target]), ...descriptions]);
    const chunkSize = readPack(60, index.indexRecord.dataOffset).readUInt32LE(40);
    const changedChunks = new Set();
    function markChanged(buffer, offset, length) {
      const start = buffer.byteOffset - index.raw.byteOffset + offset;
      const last = start + length - 1;
      for (let chunk = Math.floor(start / chunkSize); chunk <= Math.floor(last / chunkSize); chunk++) {
        changedChunks.add(chunk);
      }
    }

    const payloads = new Map();
    const skipped = [];
    let tables = 0;
    let imageResources = 0;
    let redirects = 0;
    for (const { target, source, isTable } of pairs) {
      const targetOffset = locations.get(target);
      const sourceOffset = locations.get(source);
      const oldPointer = index.files.subarray(targetOffset + 8, targetOffset + 20);
      const newPointer = index.files.subarray(sourceOffset + 8, sourceOffset + 20);
      const alreadyRedirected = oldPointer.equals(newPointer);
      const translation = readIndexedAsset(index, sourceOffset, payloads);
      if (isTable) {
        if (alreadyRedirected) {
          tableLayout(translation);
        } else if (!compatibleTable(basename(target), readIndexedAsset(index, targetOffset, payloads), translation)) {
          skipped.push(target);
          continue;
        }
        tables++;
      } else {
        imageResources++;
      }
      if (alreadyRedirected) continue;
      redirects++;
      if (prepareChanges) {
        newPointer.copy(oldPointer);
        markChanged(index.files, targetOffset + 8, 12);
      }
    }
    payloads.clear();

    if (patchModes[patchMode].slot === 'japanese') {
      const paired = new Set(pairs.map(pair => pair.target));
      for (const name of preserveEnglishForFilters) {
        const target = `data/balance/japanese/${name}`;
        if (!paired.has(target) || skipped.includes(target)) {
          throw new Error(`無法將 ${target} 改為繁中，已停止套用蓋日文全中文版。`);
        }
      }
    }

    const groups = new Map();
    for (const description of descriptions) {
      const cursor = locations.get(description);
      const number = index.files.readUInt32LE(cursor + 8);
      if (!groups.has(number)) groups.set(number, []);
      groups.get(number).push({ path: description, cursor });
    }

    const changes = [];
    const bundleChanges = new Map();
    const checkedDirectories = new Set([index.root.offset, index.bundleFolder.offset]);
    let localized = 0;
    let fallback = 0;
    let descriptionChanges = 0;
    for (const [number, targets] of groups) {
      const { bundle, record, parents } = lookupPackedBundle(index, number);
      for (const directory of parents) {
        if (checkedDirectories.has(directory.offset)) continue;
        verifyDirectory(directory);
        checkedDirectories.add(directory.offset);
      }
      verifyPayloadDigest(record);
      const payload = decodeRecord(record);
      if (payload.length !== bundle.size) throw new Error(`Wrong bundle payload size for ${bundle.name}`);

      let appendAt = bundle.size;
      const additions = [];
      for (const { path: description, cursor } of targets) {
        const start = index.files.readUInt32LE(cursor + 12);
        const end = start + index.files.readUInt32LE(cursor + 16);
        const asset = payload.subarray(start, end);
        const { data, statistics } = putTraditionalChineseInSegment(asset, description, csdLocale);
        localized += statistics.withTraditional;
        fallback += statistics.fallback;
        if (statistics.changed === 0) {
          if (!data.equals(asset)) throw new Error(`Unverifiable CSD round trip for ${description}`);
          continue;
        }
        descriptionChanges++;
        if (!prepareChanges) continue;
        index.files.writeUInt32LE(appendAt, cursor + 12);
        index.files.writeUInt32LE(data.length, cursor + 16);
        markChanged(index.files, cursor + 12, 8);
        appendAt += data.length;
        additions.push(data);
      }
      if (additions.length === 0) continue;
      const encoded = appendBundleContents(record, bundle.size, additions);
      if (encoded.size !== appendAt) throw new Error(`Wrong rewritten size for ${bundle.name}`);
      index.raw.writeUInt32LE(encoded.size, bundle.sizeOffset);
      markChanged(index.raw, bundle.sizeOffset, 4);
      const change = { record, parents, segments: encoded.segments, ...(loose ? { number, originalSize: bundle.size } : {}) };
      changes.push(change);
      bundleChanges.set(number, { change, record, parents, originalSize: bundle.size, additions, appendAt });
    }
    if (localized === 0) throw new Error('共用說明檔沒有可用的官方繁中段落');

    let fontChanges = 0;
    let fontContent = null;
    if (patchModes[patchMode].slot === 'japanese') {
      const fontLocations = locateAssets(index, [japaneseUISettings, chineseFont]);
      const cursor = fontLocations.get(japaneseUISettings);
      const number = index.files.readUInt32LE(cursor + 8);
      const existing = bundleChanges.get(number);
      const { bundle, record, parents } = existing
        ? { bundle: index.bundles[number], record: existing.record, parents: existing.parents }
        : lookupPackedBundle(index, number);
      for (const directory of parents) {
        if (checkedDirectories.has(directory.offset)) continue;
        verifyDirectory(directory);
        checkedDirectories.add(directory.offset);
      }
      verifyPayloadDigest(record);
      const payload = decodeRecord(record);
      const originalSize = existing ? existing.originalSize : bundle.size;
      if (payload.length !== originalSize) throw new Error(`Wrong bundle payload size for ${bundle.name}`);
      const start = index.files.readUInt32LE(cursor + 12);
      const end = start + index.files.readUInt32LE(cursor + 16);
      if (end > payload.length) throw new Error(`Asset range outside bundle for ${japaneseUISettings}`);
      const result = addChineseFonts(payload.subarray(start, end));
      fontContent = createHash('sha256').update(result.data).digest('hex');
      if (result.changed) {
        fontChanges++;
        if (prepareChanges) {
          const appendAt = existing ? existing.appendAt : bundle.size;
          if (appendAt + result.data.length > 0xffffffff) throw new Error(`Bundle too large for ${bundle.name}`);
          const additions = existing ? existing.additions : [];
          additions.push(result.data);
          index.files.writeUInt32LE(appendAt, cursor + 12);
          index.files.writeUInt32LE(result.data.length, cursor + 16);
          markChanged(index.files, cursor + 12, 8);
          const encoded = appendBundleContents(record, originalSize, additions);
          if (encoded.size !== appendAt + result.data.length) throw new Error(`Wrong rewritten size for ${bundle.name}`);
          index.raw.writeUInt32LE(encoded.size, bundle.sizeOffset);
          markChanged(index.raw, bundle.sizeOffset, 4);
          if (existing) {
            existing.change.segments = encoded.segments;
            existing.appendAt = encoded.size;
          } else {
            const change = { record, parents, segments: encoded.segments, ...(loose ? { number, originalSize: bundle.size } : {}) };
            changes.push(change);
            bundleChanges.set(number, { change, record, parents, originalSize, additions, appendAt: encoded.size });
          }
        }
      }
    }

    const effectContents = new Map();
    const effects = {
      files: 0, removed: 0, unsupported: [],
      categories: Object.fromEntries(Object.keys(effectCategories).map(key => [key, { files: 0, removed: 0 }])),
    };
    if (includeEffects) {
      const candidates = effectPaths(index);
      const shared = monsterSharedEffects(index, candidates);
      for (const path of [...shared]) {
        if (simplifySharedFireFloor(path)) shared.delete(path);
      }
      effects.sharedWithMonsters = [...shared].sort();
      const locations = locateAssets(index, candidates.filter(path => !shared.has(path)), false);
      const effectGroups = new Map();
      for (const [assetPath, cursor] of locations) {
        const number = index.files.readUInt32LE(cursor + 8);
        if (!effectGroups.has(number)) effectGroups.set(number, []);
        effectGroups.get(number).push({ path: assetPath, cursor });
      }
      for (const [number, targets] of effectGroups) {
        const existing = bundleChanges.get(number);
        const { bundle, record, parents } = existing
          ? { bundle: index.bundles[number], record: existing.record, parents: existing.parents }
          : lookupPackedBundle(index, number);
        for (const directory of parents) {
          if (checkedDirectories.has(directory.offset)) continue;
          verifyDirectory(directory);
          checkedDirectories.add(directory.offset);
        }
        verifyPayloadDigest(record);
        const payload = decodeRecord(record);
        const originalSize = existing ? existing.originalSize : bundle.size;
        if (payload.length !== originalSize) throw new Error(`Wrong bundle payload size for ${bundle.name}`);

        let appendAt = existing ? existing.appendAt : bundle.size;
        const additions = existing ? existing.additions : [];
        let added = 0;
        for (const target of targets) {
          const start = index.files.readUInt32LE(target.cursor + 12);
          const end = start + index.files.readUInt32LE(target.cursor + 16);
          const asset = payload.subarray(start, end);
          let result;
          try {
            result = reducePet(asset, target.path);
          } catch (error) {
            // Unknown particle formats remain untouched after game updates.
            effects.unsupported.push(`${target.path}: ${error.message}`);
            continue;
          }
          if (result.removed === 0) continue;
          effects.files++;
          effects.removed += result.removed;
          effects.categories[result.category].files++;
          effects.categories[result.category].removed += result.removed;
          if (!prepareChanges) continue;
          if (appendAt + result.data.length > 0xffffffff) throw new Error(`Bundle too large for ${bundle.name}`);
          index.files.writeUInt32LE(appendAt, target.cursor + 12);
          index.files.writeUInt32LE(result.data.length, target.cursor + 16);
          markChanged(index.files, target.cursor + 12, 8);
          appendAt += result.data.length;
          additions.push(result.data);
          effectContents.set(target.path, createHash('sha256').update(result.data).digest('hex'));
          added++;
        }
        if (added === 0) continue;
        const encoded = appendBundleContents(record, originalSize, additions);
        if (encoded.size !== appendAt) throw new Error(`Wrong rewritten size for ${bundle.name}`);
        index.raw.writeUInt32LE(encoded.size, bundle.sizeOffset);
        markChanged(index.raw, bundle.sizeOffset, 4);
        if (existing) existing.change.segments = encoded.segments;
        else changes.push({ record, parents, segments: encoded.segments, ...(loose ? { number, originalSize } : {}) });
      }
    }

    const custom = {
      files: 0, removed: 0, unsupported: [],
      options: Object.fromEntries(Object.keys(customEffectOptions).map(key => [key, 0])),
    };
    if (customEffects && (prepareChanges || checkCustomEffects)) {
      console.log('正在讀取自訂特效所需的遊戲資源。');
      const allPaths = new Set();
      for (let cursor = 0; cursor < index.directories.length; cursor += 20) {
        const start = index.directories.readUInt32LE(cursor + 8);
        const size = index.directories.readUInt32LE(cursor + 12);
        if (start + size > index.paths.length) throw new Error('Invalid GGPK path table range');
        for (const name of parsePaths(index.paths.subarray(start, start + size))) {
          const path = name.toLowerCase();
          if (/\.(?:pet|ao|env|mat|hlsl|ffx|trl)$/.test(path)) allPaths.add(path);
        }
      }
      const selected = new Set(customEffects);
      const context = collectCustomEffects(allPaths, selected,
        (paths, visit) => { if (paths.length) visitPartialAssets(index, paths, visit); });
      const protectedCandidates = [...context.assets.keys()].filter(path => path.endsWith('.pet') &&
        ((selected.has('skills') && isPlayerSkill(path) && !isFloorEffect(path)) ||
         (selected.has('basic') && effectCategory(path) && !isFloorEffect(path)) ||
         (selected.has('floors') && isFloorEffect(path)) ||
         (selected.has('environment') && context.weatherParticles.has(path))));
      // Include statically selected environmental particles as well.
      if (selected.has('environment')) {
        for (const path of context.assets.keys()) {
          if (path.endsWith('.pet') && !isPlayerSkill(path) &&
              /^metadata\/(?:particles|effects\/environment|effects\/weather_attachments|terrain)\//.test(path)) {
            protectedCandidates.push(path);
          }
        }
      }
      for (const path of context.assets.keys()) {
        if (additionalOptionsFor(path, context).some(option => selected.has(option) && option !== 'distortion')) {
          protectedCandidates.push(path);
        }
      }
      context.shared = protectedCandidates.length
        ? monsterSharedEffects(index, [...new Set(protectedCandidates)])
        : new Set();
      if (selected.has('floors')) {
        for (const path of [...context.shared]) {
          if (simplifySharedFireFloor(path)) context.shared.delete(path);
        }
      }

      const modified = new Map();
      for (const [path, asset] of context.assets) {
        const result = transformCustomEffect(asset, path, selected, context);
        custom.unsupported.push(...result.errors);
        if (result.applied.length === 0) continue;
        modified.set(path, result.data);
        custom.files++;
        custom.removed += result.removed;
        for (const option of result.applied) custom.options[option]++;
      }
      context.assets.clear();

      if (prepareChanges && modified.size > 0) {
        const locations = locateAssets(index, [...modified.keys()]);
        const customGroups = new Map();
        for (const [assetPath, cursor] of locations) {
          const number = index.files.readUInt32LE(cursor + 8);
          if (!customGroups.has(number)) customGroups.set(number, []);
          customGroups.get(number).push({ path: assetPath, cursor });
        }
        for (const [number, targets] of customGroups) {
          const existing = bundleChanges.get(number);
          const { bundle, record, parents } = existing
            ? { bundle: index.bundles[number], record: existing.record, parents: existing.parents }
            : lookupPackedBundle(index, number);
          for (const directory of parents) {
            if (checkedDirectories.has(directory.offset)) continue;
            verifyDirectory(directory);
            checkedDirectories.add(directory.offset);
          }
          verifyPayloadDigest(record);
          const originalSize = existing ? existing.originalSize : bundle.size;
          let appendAt = existing ? existing.appendAt : bundle.size;
          const additions = existing ? existing.additions : [];
          for (const target of targets) {
            const data = modified.get(target.path);
            if (appendAt + data.length > 0xffffffff) throw new Error(`Bundle too large for ${bundle.name}`);
            index.files.writeUInt32LE(appendAt, target.cursor + 12);
            index.files.writeUInt32LE(data.length, target.cursor + 16);
            markChanged(index.files, target.cursor + 12, 8);
            appendAt += data.length;
            additions.push(data);
            effectContents.set(target.path, createHash('sha256').update(data).digest('hex'));
          }
          const encoded = appendBundleContents(record, originalSize, additions);
          if (encoded.size !== appendAt) throw new Error(`Wrong rewritten size for ${bundle.name}`);
          index.raw.writeUInt32LE(encoded.size, bundle.sizeOffset);
          markChanged(index.raw, bundle.sizeOffset, 4);
          if (existing) {
            existing.change.segments = encoded.segments;
            existing.appendAt = encoded.size;
          } else {
            const change = { record, parents, segments: encoded.segments, ...(loose ? { number, originalSize: bundle.size } : {}) };
            changes.push(change);
            bundleChanges.set(number, { change, record, parents, originalSize, additions, appendAt: encoded.size });
          }
        }
      }
    }

    let steamPatch;
    if (loose && changedChunks.size > 0) {
      // Keep the original bundle sizes in the index.
      for (const change of changes) index.raw.writeUInt32LE(change.originalSize, index.bundles[change.number].sizeOffset);
      steamPatch = loose.build(index, changes.map(change => ({ ...change, additions: change.segments })));
    } else if (changedChunks.size > 0) {
      const segments = encodeUpdatedIndex(index, changedChunks);
      changes.push({ record: index.indexRecord, parents: [index.root, index.bundleFolder], segments });
    }
    return {
      charactersRedirected: charactersRedirected(index),
      revision, digest, rootDigest, changes, redirects, descriptionChanges, localized, fallback, unmatched,
      tables, imageResources, descriptions: descriptions.length, skipped, filterPreserved,
      filterSafety, patchMode, effects, custom, effectContents, fontChanges, fontContent,
      ...(steamPatch ? { steamPatch } : {}),
    };
  });
}

function isSameFile(expected, actual) {
  return actual?.isFile() && expected.dev === actual.dev && expected.ino === actual.ino &&
    expected.size === actual.size && expected.mtimeNs === actual.mtimeNs;
}

function unchanged(path, expected) {
  const current = lstatSync(path, { bigint: true });
  if (!isSameFile(expected, current) || expected.ctimeNs !== current.ctimeNs) {
    throw new Error(`讀取期間檔案有變動，請關閉遊戲與更新器後再執行 ${path}`);
  }
}

function writeStagedRecords(path, source, changes) {
  withArchive(path, staged => {
    if (staged.ino === source.revision.ino || staged.dev !== source.revision.dev || staged.size !== source.revision.size) {
      throw new Error('找不到獨立的 GGPK 工作副本');
    }
    const original = indexedRoot();
    if (storedDigest(original.indexRecord).toString('hex') !== source.digest ||
        storedDigest(original.root).toString('hex') !== source.rootDigest) {
      throw new Error('工作副本的索引或資料樹與更新後的 GGPK 不符');
    }

    const updatedDigests = new Map();
    const directories = new Map();
    const fileUpdates = [];
    let end = Number(staged.size);
    for (const { record, parents, segments } of changes) {
      if (record.kind !== 'FILE' || record.linkOffset === undefined || updatedDigests.has(record.offset)) {
        throw new Error(`Invalid record replacement for ${record.name}`);
      }
      const hash = createHash('sha256');
      for (const segment of segments) hash.update(segment);
      const checksum = hash.digest();
      const prefix = readPack(record.dataOffset - record.offset, record.offset);
      const originalRecordLength = prefix.readUInt32LE(0);
      const newRecordLength = prefix.length + segments.reduce((sum, segment) => sum + segment.length, 0);
      prefix.writeUInt32LE(newRecordLength, 0);
      checksum.copy(prefix, 12);
      updatedDigests.set(record.offset, checksum);
      parents.forEach((directory, depth) => directories.set(directory.offset, { directory, depth }));
      fileUpdates.push({ record, prefix, segments, newOffset: end, originalRecordLength });
      end += newRecordLength;
    }

    const directoryUpdates = [...directories.values()].sort((a, b) => b.depth - a.depth);
    for (const { directory } of directoryUpdates) {
      verifyDirectory(directory);
      updatedDigests.set(directory.offset, directoryDigest(directory, updatedDigests));
    }

    const writer = openSync(path, constants.O_RDWR | constants.O_NOFOLLOW);
    function write(bytes, at) {
      if (writeSync(writer, bytes, 0, bytes.length, at) !== bytes.length) throw new Error(`Short GGPK write at ${at}`);
    }
    try {
      const current = fstatSync(writer, { bigint: true });
      if (!isSameFile(staged, current) || staged.ctimeNs !== current.ctimeNs) throw new Error('工作副本已變動');
      for (const { newOffset, prefix, segments } of fileUpdates) {
        let position = newOffset;
        for (const segment of [prefix, ...segments]) {
          write(segment, position);
          position += segment.length;
        }
      }
      fsyncSync(writer);
      const pointer = Buffer.alloc(8);
      for (const { record, newOffset } of fileUpdates) {
        pointer.writeBigUInt64LE(BigInt(newOffset));
        write(pointer, record.linkOffset);
      }
      for (const { directory } of directoryUpdates) write(updatedDigests.get(directory.offset), directory.offset + 16);
      let freeHead = readPack(8, 20).readBigUInt64LE(0);
      for (const { record, originalRecordLength } of fileUpdates) {
        const free = Buffer.alloc(16);
        free.writeUInt32LE(originalRecordLength, 0);
        free.write('FREE', 4, 'ascii');
        free.writeBigUInt64LE(freeHead, 8);
        write(free, record.offset);
        freeHead = BigInt(record.offset);
      }
      pointer.writeBigUInt64LE(freeHead);
      write(pointer, 20);
      fsyncSync(writer);
    } finally {
      closeSync(writer);
    }
  });
}

function readBuild(directory) {
  const plist = join(directory, gameApp, 'Contents/Info.plist');
  const build = execFileSync('/usr/libexec/PlistBuddy', ['-c', 'Print :CFBundleVersion', plist], { encoding: 'utf8' }).trim();
  if (!/^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/.test(build)) throw new Error('無法識別 PoE 2 客戶端版本');
  return build;
}

function readOriginalLanguage(directory) {
  const preferences = join(directory, 'Preferences/poe2_production_Config.ini');
  try {
    const config = readFileSync(preferences, 'utf8');
    const code = config.match(/^\s*language\s*=\s*([^\s;#]+)/mi)?.[1];
    return code && localeCode.test(code) ? code : 'en-US';
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    return 'en-US';
  }
}

function assertGameClosed(directory, app = gameApp) {
  // Only block the real game / PackCheck under Path of Exile 2.app.
  // Do NOT match this tool's native UI binary (…/PoE2一鍵繁中啟動器.app/…/PoE2Launcher):
  // that false positive made「繁中啟動／還原啟動」always exit 1 while the app was open.
  const executables = join(directory, app, 'Contents/MacOS') + '/';
  const bareGame = /^(?:.*\/Contents\/MacOS\/)?(?:Path of Exile 2|PackCheck)$/;
  const output = execFileSync('/bin/ps', ['-axo', 'pid=,comm='], { encoding: 'utf8' });
  for (const line of output.split('\n')) {
    const match = line.match(/^\s*(\d+)\s+(.+)$/);
    if (!match) continue;
    const [, pid, command] = match;
    if (command.startsWith(executables) || bareGame.test(command)) {
      throw new Error(
        `偵測到 Path of Exile 2 仍在執行：PID ${pid}（${command}）。` +
        `請關閉遊戲與官方啟動器後再執行（本工具的「PoE2一鍵繁中啟動器」可保持開啟）。`);
    }
  }
}

function fileOperation(operation, source, destination) {
  try {
    execFileSync(fileOperations, [operation, source, destination], { encoding: 'utf8', stdio: ['ignore', 'ignore', 'pipe'] });
  } catch (error) {
    throw new Error(`GGPK 檔案操作失敗 ${operation} ${destination}\n${error.stderr?.trim() || error.message}`);
  }
}

function revisionAt(path) {
  try {
    return lstatSync(path, { bigint: true });
  } catch (error) {
    if (error.code !== 'ENOENT') throw error;
    return undefined;
  }
}

function fingerprint(path) {
  return withArchive(path, revision => {
    const { root, indexRecord } = indexedRoot();
    return { revision, digest: storedDigest(indexRecord).toString('hex'), rootDigest: storedDigest(root).toString('hex') };
  });
}

function cloneVerified(source, destination, expected) {
  unchanged(source, expected.revision);
  fileOperation('clone', source, destination);
  const cloned = fingerprint(destination);
  if (cloned.revision.dev !== expected.revision.dev || cloned.revision.ino === expected.revision.ino ||
      !matchesSnapshot(cloned, describeSnapshot(source, expected))) {
    throw new Error(`GGPK 副本驗證失敗 ${destination}`);
  }
  return cloned;
}

function describeSnapshot(path, entry) {
  return { name: basename(path), digest: entry.digest, rootDigest: entry.rootDigest, size: entry.revision.size.toString() };
}

function matchesSnapshot(entry, snapshot) {
  return entry.digest === snapshot.digest && entry.rootDigest === snapshot.rootDigest && entry.revision.size.toString() === snapshot.size;
}

function storeReceipt(backup, build, locale, original, localizedPath, localized) {
  const receipt = {
    format: 2, build, locale, patchMode, created: Date.now(),
    preservedFilterTables: [...preserveEnglishForFilters],
    ...(patchMode === 'english-slot-filter-safe' ? { preservedCharacterTable: true } : {}),
    ...(optimizeEffects ? { effectsOptimization: effectsVersion } : {}),
    ...(customEffects ? { customEffects: { version: customEffectsVersion, options: customEffects } } : {}),
    ...(patchMode === 'japanese-slot' ? { japaneseFontFix: japaneseFontVersion } : {}),
    original: describeSnapshot(backup, original),
    localized: describeSnapshot(localizedPath, localized),
  };
  const destination = `${backup}.json`;
  const file = openSync(destination, constants.O_WRONLY | constants.O_CREAT | constants.O_EXCL, 0o600);
  try {
    const data = Buffer.from(`${JSON.stringify(receipt, null, 2)}\n`);
    if (writeSync(file, data, 0, data.length) !== data.length) throw new Error('無法寫入還原紀錄');
    fsyncSync(file);
  } finally {
    closeSync(file);
  }
}

function backupBuildName(name) {
  const match = name.match(/^Content\.ggpk\.before-zh-Hant-([A-Za-z0-9][A-Za-z0-9._]{0,63})-[A-Za-z0-9]{6}(?:\.zh-Hant|\.json)?$/);
  return match?.[1];
}

function loadReceipts(directory) {
  const receipts = [];
  for (const file of readdirSync(directory, { withFileTypes: true })) {
    if (!file.isFile() || !backupFile.test(file.name) || !file.name.endsWith('.json')) continue;
    const path = join(directory, file.name);
    const metadata = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW);
    try {
      const fileStat = fstatSync(metadata);
      if (!fileStat.isFile() || fileStat.size > 4096) continue;
      const receipt = JSON.parse(readFileSync(metadata, 'utf8'));
      const backupName = file.name.slice(0, -5);
      function validSnapshot(snapshot, expectedName) {
        return snapshot?.name === expectedName && /^[a-f0-9]{64}$/.test(snapshot.digest) &&
          /^[a-f0-9]{64}$/.test(snapshot.rootDigest) && /^[0-9]+$/.test(snapshot.size);
      }
      if (![1, 2].includes(receipt?.format) || typeof receipt.build !== 'string' || !localeCode.test(receipt.locale) ||
          backupBuildName(backupName) !== receipt.build ||
          !validSnapshot(receipt.original, backupName) || !validSnapshot(receipt.localized, `${backupName}.zh-Hant`)) continue;
      receipts.push(receipt);
    } catch (error) {
      if (!(error instanceof SyntaxError)) throw error;
    } finally {
      closeSync(metadata);
    }
  }
  return receipts.sort((a, b) => b.created - a.created);
}

function classifyReceipt(receipt, entry) {
  const original = matchesSnapshot(entry, receipt.original);
  const localized = matchesSnapshot(entry, receipt.localized);
  return { receipt, original, localized };
}

function findReceipt(directory, build, entry) {
  const found = [];
  for (const receipt of loadReceipts(directory)) {
    if (receipt.build !== build) continue;
    const classified = classifyReceipt(receipt, entry);
    if (classified.original || classified.localized) found.push(classified);
  }
  return found[0];
}

function findReceiptMatchingArchive(directory, entry) {
  for (const receipt of loadReceipts(directory)) {
    const classified = classifyReceipt(receipt, entry);
    if (classified.original || classified.localized) return classified;
  }
  return undefined;
}

// Live GGPK still belongs to an older client backup, even if the receipt JSON is gone.
function foreignBackupMatch(directory, build, entry) {
  const size = entry.revision.size.toString();
  for (const file of readdirSync(directory, { withFileTypes: true })) {
    if (!file.isFile() || !backupFile.test(file.name) || file.name.endsWith('.json')) continue;
    const fileBuild = backupBuildName(file.name);
    if (!fileBuild || fileBuild === build) continue;
    const path = join(directory, file.name);
    const revision = revisionAt(path);
    if (!revision?.isFile() || revision.size.toString() !== size) continue;
    const backup = fingerprint(path);
    if (backup.digest === entry.digest && backup.rootDigest === entry.rootDigest) {
      return { name: file.name, build: fileBuild };
    }
  }
  return undefined;
}

function staleArchiveBuild(directory, build, entry) {
  const matching = findReceiptMatchingArchive(directory, entry);
  if (matching && matching.receipt.build !== build) return matching.receipt.build;
  return foreignBackupMatch(directory, build, entry)?.build;
}

function archiveLooksLocalized(path) {
  const plan = planArchive(path, false, false);
  return plan.redirects === 0 && plan.descriptionChanges === 0;
}

function restoreLaunchLocale() {
  return patchModes[patchMode].slot === 'english' ? 'en-US' : playLocale;
}

// Every apply leaves a full-size backup set. Only the set matching the active archive can still be
// restored, so earlier sets (including those of older builds) are dropped once a newer one is in use.
// Cleanup is best effort and never fails the run.
function removeSupersededBackups(directory, keptBackup) {
  const kept = [keptBackup, `${keptBackup}.zh-Hant`, `${keptBackup}.json`];
  let stale;
  try {
    // A set with a missing file cannot be restored, so it must not displace the others.
    if (!kept.every(name => revisionAt(join(directory, name))?.isFile())) return;
    stale = readdirSync(directory, { withFileTypes: true })
      .filter(file => file.isFile() && backupFile.test(file.name) && !kept.includes(file.name))
      .map(file => file.name)
      // Receipts go first so an interrupted cleanup never leaves a record pointing at removed archives.
      .sort((a, b) => Number(b.endsWith('.json')) - Number(a.endsWith('.json')));
  } catch (error) {
    console.warn(`無法檢查舊備份\n${error.message}`);
    return;
  }
  let removed = 0;
  for (const name of stale) {
    try {
      unlinkSync(join(directory, name));
      removed++;
    } catch (error) {
      console.warn(`無法刪除舊備份 ${name}\n${error.message}`);
    }
  }
  if (removed > 0) console.log(`已清除 ${removed} 個舊備份檔，保留 ${keptBackup} 這一組。`);
}

function commitArchive(active, staged, backup, original, candidate, saved) {
  let swapError;
  try {
    fileOperation('swap', staged, active);
  } catch (error) {
    swapError = error;
  }

  const candidateInstalled = isSameFile(candidate, revisionAt(active));
  if (!candidateInstalled) throw swapError ?? new Error(`換檔時活躍 GGPK 有變動。備份位於 ${backup}`);
  if (!isSameFile(original, revisionAt(staged))) {
    // Keep an update that won the race between our preflight and the atomic swap.
    try { fileOperation('swap', staged, active); } catch (error) { console.error(error.message); }
    throw new Error(`換檔時偵測到 GGPK 有其他變動。換檔前的備份位於 ${backup}`);
  }

  // The backup already exists independently. Move the exact displaced file into its place.
  unchanged(backup, saved);
  renameSync(staged, backup);
}

function cleanupStaging(scratch, staged, attemptedSwap, candidate) {
  try {
    const remaining = revisionAt(staged);
    if (remaining && attemptedSwap && !isSameFile(candidate, remaining)) {
      console.warn(`待確認的原始 GGPK 保留在 ${staged}`);
    } else {
      if (remaining) unlinkSync(staged);
      rmdirSync(scratch);
    }
  } catch (error) {
    console.warn(`無法清理工作目錄 ${scratch}\n${error.message}`);
  }
}

function applyChanges(directory, active, build, plan, originalLocale) {
  const scratch = mkdtempSync(join(directory, stagingPrefix));
  const staged = join(scratch, 'Content.ggpk');
  const suffix = basename(scratch).slice(stagingPrefix.length);
  const backup = join(directory, `${backupPrefix}${build}-${suffix}`);
  let verified;
  let attemptedSwap = false;
  try {
    unchanged(active, plan.revision);
    console.log('以 APFS 建立工作副本。');
    fileOperation('clone', active, staged);
    unchanged(active, plan.revision);
    writeStagedRecords(staged, plan, plan.changes);

    console.log('重新讀取工作副本，核對繁中資源與 GGPK 索引。');
    verified = planArchive(staged, false);
    if (optimizeEffects || customEffects) {
      withArchive(staged, () => {
        const index = loadIndex();
        const expected = plan.effectContents;
        const locations = locateAssets(index, [...expected.keys()]);
        const groups = new Map();
        for (const [assetPath, cursor] of locations) {
          const number = index.files.readUInt32LE(cursor + 8);
          if (!groups.has(number)) groups.set(number, []);
          groups.get(number).push({ assetPath, cursor });
        }
        for (const targets of groups.values()) {
          const cache = new Map();
          for (const { assetPath, cursor } of targets) {
            const data = readIndexedAsset(index, cursor, cache);
            if (createHash('sha256').update(data).digest('hex') !== expected.get(assetPath)) {
              throw new Error(`特效資源讀回驗證失敗 ${assetPath}`);
            }
          }
        }
      });
    }
    if (verified.redirects > 0 || verified.descriptionChanges > 0 || verified.fontChanges > 0 ||
        verified.fontContent !== plan.fontContent || verified.digest === plan.digest ||
        verified.tables !== plan.tables || verified.imageResources !== plan.imageResources ||
        verified.descriptions !== plan.descriptions || verified.localized !== plan.localized ||
        verified.skipped.join('\n') !== plan.skipped.join('\n') ||
        verified.filterPreserved.join('\n') !== plan.filterPreserved.join('\n') || verified.charactersRedirected) {
      throw new Error('工作副本的讀回驗證失敗');
    }
    if (readBuild(directory) !== build) throw new Error('處理期間 PoE 2 的版本有變動，請更新完再執行');
    assertGameClosed(directory);
    const saved = cloneVerified(active, backup, plan);
    const localizedPath = `${backup}.zh-Hant`;
    cloneVerified(staged, localizedPath, verified);
    storeReceipt(backup, build, originalLocale, saved, localizedPath, verified);
    console.log(`換檔前的 GGPK 已備份至 ${backup}`);
    unchanged(staged, verified.revision);
    if (readBuild(directory) !== build) throw new Error('換檔前偵測到 PoE 2 版本已變動');
    assertGameClosed(directory);
    unchanged(active, plan.revision);
    attemptedSwap = true;
    commitArchive(active, staged, backup, plan.revision, verified.revision, saved.revision);
    removeSupersededBackups(directory, basename(backup));
    return verified.digest;
  } finally {
    cleanupStaging(scratch, staged, attemptedSwap, verified?.revision);
  }
}

function switchSnapshot(directory, active, build, entry, current, target) {
  const currentPath = join(directory, current.name);
  const targetPath = join(directory, target.name);
  if (backupBuildName(current.name) !== build || backupBuildName(target.name) !== build) {
    throw new Error(`不能把舊版 GGPK 備份換回目前的 PoE 2 ${build}`);
  }
  const desired = fingerprint(targetPath);
  if (!matchesSnapshot(desired, target)) throw new Error(`GGPK 備份與版本紀錄不符 ${targetPath}`);

  // A missing safety copy can be recreated from the matching active archive.
  const saved = revisionAt(currentPath) ? fingerprint(currentPath) : cloneVerified(active, currentPath, entry);
  if (!matchesSnapshot(saved, current)) throw new Error(`GGPK 備份與版本紀錄不符 ${currentPath}`);

  const scratch = mkdtempSync(join(directory, stagingPrefix));
  const staged = join(scratch, 'Content.ggpk');
  let candidate;
  let attemptedSwap = false;
  try {
    candidate = cloneVerified(targetPath, staged, desired);
    if (readBuild(directory) !== build) throw new Error('換檔前偵測到 PoE 2 版本已變動');
    assertGameClosed(directory);
    unchanged(active, entry.revision);
    unchanged(currentPath, saved.revision);
    attemptedSwap = true;
    commitArchive(active, staged, currentPath, entry.revision, candidate.revision, saved.revision);
  } finally {
    cleanupStaging(scratch, staged, attemptedSwap, candidate?.revision);
  }
}

function launchGame(directory, locale, skipPatch) {
  launchStandaloneWithOptionalController(directory, locale, skipPatch);
  console.log('已開啟 Path of Exile 2。若啟動器顯示 Launch，請按下繼續。');
}

const planCoverage = plan => `${plan.tables} 張文字表、${plan.imageResources} 個圖片資源、${plan.descriptions} 個說明檔，含 ${plan.localized} 段官方繁中說明。`;
const planPairLabel = () => (patchModes[patchMode].slot === 'japanese' ? '日文' : '英文');

function reportPlan(plan, mode) {
  if (plan.charactersRedirected) {
    throw new Error(`${charactersTable} 仍指向繁中，會造成怪物 Invalid class 錯誤。請先還原，再重新套用繁中。`);
  } else if (patchModes[patchMode].slot === 'english') {
    console.log(`為避免怪物職業錯誤，${charactersTable} 維持英文、未改指向繁中`);
  }
  if (plan.filterPreserved.length > 0) {
    console.log(`為保留英文篩選器／市集英文名，以下名表維持英文、未改指向繁中\n${plan.filterPreserved.join('\n')}`);
  }
  for (const note of plan.filterSafety?.notes ?? []) console.log(`檢核：${note}`);
  if (plan.skipped.length > 0) console.warn(`以下資料表的語系版本結構不同，已跳過\n${plan.skipped.join('\n')}`);
  if (optimizeEffects) {
    for (const [category, label] of Object.entries(effectCategories)) {
      const result = plan.effects.categories[category];
      console.log(`特效優化 ${category} ${label}：${result.files} 個檔案，減少 ${result.removed} 個粒子發射器。`);
    }
    if (plan.effects.unsupported.length > 0) {
      console.warn(`以下特效檔格式未支援，保留原樣\n${plan.effects.unsupported.join('\n')}`);
    }
    if (mode !== 'check' && plan.effects.files === 0) {
      throw new Error('這個遊戲版本沒有可安全優化的特效。請改用「中文化」。');
    }
  }
  if (customEffects) {
    for (const option of customEffects) {
      console.log(`自訂特效 ${customEffectOptions[option]}：${plan.custom.options[option]} 個檔案。`);
    }
    if (plan.custom.unsupported.length > 0) {
      console.warn(`有 ${plan.custom.unsupported.length} 項特效格式未支援，該項保留原樣。`);
      for (const line of plan.custom.unsupported.slice(0, 20)) console.warn(line);
    }
    if (mode !== 'check') {
      const missing = customEffects.filter(option => plan.custom.options[option] === 0);
      if (missing.length > 0) {
        throw new Error(`這個遊戲版本找不到可套用的特效：${missing.map(option => customEffectOptions[option]).join('、')}。請取消這些選項後再試。`);
      }
    }
  }
  if (plan.unmatched > 0) console.log(`${plan.unmatched} 個繁中資源在此版本找不到完整的${planPairLabel()}配對。`);
  if (plan.fontChanges > 0) console.log('日文全中文化將加入遊戲內建的繁中字型 Noto Sans CJK TC。');
}

function steamEngine() {
  const settings = {
    patchMode,
    ...(optimizeEffects ? { effectsOptimization: effectsVersion } : {}),
    ...(customEffects ? { customEffects: { version: customEffectsVersion, options: customEffects } } : {}),
    ...(patchMode === 'japanese-slot' ? { japaneseFontFix: japaneseFontVersion } : {}),
  };
  const label = value => (patchModes[value.patchMode]?.label ?? String(value.patchMode)) +
    (value.customEffects ? '＋自訂特效優化' : value.effectsOptimization ? '＋特效優化' : '');
  return {
    settings,
    label,
    locale: playLocale,
    swap: (source, destination) => fileOperation('swap', source, destination),
    assertClosed: directory => assertGameClosed(directory, steamGameApp),
    inspect: (source, action) => withArchive(source, () => action(loadIndex())),
    plan: (source, prepare, rejectLegacy) => planArchive(source, prepare, rejectLegacy, optimizeEffects, !prepare && !rejectLegacy && steamChecking),
    assertUnpatched(source) {
      if (withArchive(source, () => hasLegacyJapaneseRedirect(loadIndex()))) {
        throw new Error('偵測到其他工具留下的日文覆蓋。請用該工具還原，或在 Steam 驗證遊戲檔案的完整性。');
      }
    },
    verifyContents(source, expected) {
      if (expected.size === 0) return;
      withArchive(source, () => {
        const index = loadIndex();
        const cache = new Map();
        for (const [assetPath, cursor] of locateAssets(index, [...expected.keys()])) {
          const data = readIndexedAsset(index, cursor, cache);
          if (createHash('sha256').update(data).digest('hex') !== expected.get(assetPath)) {
            throw new Error(`特效資源讀回驗證失敗 ${assetPath}`);
          }
        }
      });
    },
    report(plan, mode) {
      reportPlan(plan, mode);
      if (mode === 'check') {
          if (plan.redirects === 0 && plan.descriptionChanges === 0 && plan.fontChanges === 0) {
          console.log(`${planPairLabel()}語系已套用繁中（${patchModes[patchMode].label}）。已驗證 ${planCoverage(plan)}`);
        } else {
          console.log(`已驗證 ${planCoverage(plan)}`);
          console.log(`待重導 ${plan.redirects} 個${planPairLabel()}資源，並更新 ${plan.descriptionChanges} 個共用說明檔。`);
        }
      } else if (!plan.steamPatch) {
        throw new Error('目前的索引已是繁中，但缺少可驗證的還原紀錄。請在 Steam 驗證遊戲檔案的完整性後再試。');
      }
    },
    reportDone(plan, digest) {
      console.log(`繁中已套用到${planPairLabel()}語系（${patchModes[patchMode].label}）。已驗證 ${planCoverage(plan)}`);
      if (plan.fallback > 0) console.log(`官方包內有 ${plan.fallback} 段共用說明缺少繁中譯文。`);
      console.log(`新版索引 SHA-256 ${digest}`);
    },
  };
}
let steamChecking = false;

function hasStandaloneFiles(directory) {
  return existsSync(join(directory, gameApp)) || existsSync(join(directory, 'Content.ggpk'));
}

// Returns 'steam' or 'standalone'. Without options the default standalone folder keeps priority.
function chooseEdition(folder, edition, explicit) {
  if (!explicit && !edition) {
    if (revisionAt(folder)) return { kind: 'standalone', folder };
    const installs = findSteamInstalls();
    if (installs.length > 1) throw new Error(`找到多個 Steam 版安裝，請用 --game-dir 指定：${installs.join('、')}`);
    return installs.length === 1 ? { kind: 'steam', folder: installs[0] } : { kind: 'standalone', folder };
  }
  if (edition === 'steam') return { kind: 'steam', folder };
  if (edition === 'standalone') {
    if (!existsSync(join(folder, gameApp, 'Contents/Info.plist')) || !existsSync(join(folder, 'Content.ggpk'))) {
      throw new Error(`這個資料夾不是完整的官網版 PoE 2（需要 ${gameApp} 和 Content.ggpk）：${folder}`);
    }
    return { kind: 'standalone', folder };
  }
  return { kind: !hasStandaloneFiles(folder) && looksLikeSteam(folder) ? 'steam' : 'standalone', folder };
}

function main(args) {
  let folder = defaultGameDirectory;
  let explicitFolder = false;
  let edition;
  let mode = 'apply';
  let launch = true;
  configurePatchMode(defaultPatchMode);
  optimizeEffects = false;
  customEffects = null;
  for (let position = 0; position < args.length; position++) {
    const argument = args[position];
    if (argument === '--help' || argument === '-h') {
      console.log('PoE 2 一鍵繁中（篩選器安全）\n官方更新完成並關閉遊戲後，開啟啟動器並選擇中文化模式。\n' +
        '要換回套用前的版本，在啟動器選擇「還原原版（更新遊戲用）」。\n' +
        '--check  只檢查 GGPK 語系套用狀態\n--no-launch  切換後停在終端機\n' +
        '--optimize-effects  套用繁中並減少指定技能的裝飾性粒子特效\n' +
        `--custom-effects LIST  套用繁中與自選特效優化，以逗號分隔：${Object.entries(customEffectOptions).map(([key, label]) => `${key}=${label}`).join('、')}\n` +
        '--mode english-slot-filter-safe|japanese-slot  補丁模式（預設 english-slot-filter-safe）\n' +
        '--game-dir PATH  指定含有 Path of Exile 2.app 和 Content.ggpk 的目錄，或 Steam 版的遊戲目錄\n' +
        '--edition standalone|steam  指定並驗證遊戲版本類型\n' +
        '--controller on|off  開啟或關閉手把支援（會調整 Steam 啟動參數；請先結束 Steam）');
      return;
    }
    if (argument === '--controller' && ['on', 'off'].includes(args[position + 1])) {
      const value = args[++position];
      if (value === 'on') enableControllerSupport();
      else disableControllerSupport();
      return;
    }
    if (['--play', '--restore', '--check', '--diagnose'].includes(argument)) {
      mode = argument.slice(2);
    } else if (argument === '--no-launch') {
      launch = false;
    } else if (argument === '--optimize-effects') {
      optimizeEffects = true;
    } else if (argument === '--custom-effects') {
      if (customEffects) throw new Error('--custom-effects 只能指定一次');
      customEffects = parseCustomEffects(args[++position]);
    } else if (argument === '--mode' && args[position + 1] && !args[position + 1].startsWith('--')) {
      configurePatchMode(args[++position]);
    } else if (argument === '--game-dir' && args[position + 1] && !args[position + 1].startsWith('--')) {
      folder = resolve(args[++position]);
      explicitFolder = true;
    } else if (argument === '--edition' && ['standalone', 'steam'].includes(args[position + 1])) {
      edition = args[++position];
    } else {
      throw new Error(`無法識別的參數 ${argument}，請使用 --help 查看用法`);
    }
  }
  if (optimizeEffects && mode === 'restore') throw new Error('--restore 不能與 --optimize-effects 同時使用');
  if (customEffects && mode === 'restore') throw new Error('--restore 不能與 --custom-effects 同時使用');
  if (customEffects && optimizeEffects) throw new Error('--custom-effects 不能與 --optimize-effects 同時使用');
  if (process.platform !== 'darwin' || process.arch !== 'arm64') throw new Error('此工具適用於 Apple Silicon 的 macOS 原生版 PoE 2');
  const chosen = chooseEdition(folder, edition, explicitFolder);
  const directory = realpathSync(chosen.folder);
  if (chosen.kind === 'steam') {
    steamChecking = mode === 'check';
    if (mode === 'diagnose') diagnoseSteam(directory, steamEngine());
    else runSteam(directory, { mode, launch }, steamEngine());
    return;
  }
  if (mode === 'diagnose') throw new Error('官網版請使用啟動器的「檢查遊戲檔案」。');
  const build = readBuild(directory);
  const active = join(directory, 'Content.ggpk');
  if (mode !== 'check') assertGameClosed(directory);

  let previousReceipt;
  if (mode !== 'check') {
    const current = fingerprint(active);
    const staleBuild = staleArchiveBuild(directory, build, current);
    if (mode === 'play' && staleBuild) {
      throw new Error(
        `遊戲已更新到 PoE 2 ${build}，但目前 GGPK 仍是舊版 ${staleBuild}。` +
        '請先按「還原」並讓官方啟動器完成更新，再按繁中。');
    }
    const found = findReceipt(directory, build, current);
    if (mode === 'play' && !found && loadReceipts(directory).some(receipt => receipt.build !== build) &&
        archiveLooksLocalized(active)) {
      throw new Error(
        `目前 GGPK 仍像舊版繁中，尚未換成 PoE 2 ${build} 的官方檔。` +
        '請先按「還原」並讓官方啟動器完成更新，再按繁中。');
    }
    if (mode === 'restore') {
      const locale = restoreLaunchLocale();
      if (found?.localized) {
        const originalPath = join(directory, found.receipt.original.name);
        if (!revisionAt(originalPath)) {
          throw new Error('找不到這個版本的原始 GGPK 備份。請使用官方啟動器修復遊戲檔。');
        }
        switchSnapshot(directory, active, build, current, found.receipt.localized, found.receipt.original);
        console.log(`已還原套用前的英文 GGPK（PoE 2 ${build}）。`);
      } else if (found?.original) {
        console.log(`目前已是套用前的英文 GGPK（PoE 2 ${build}）。`);
      } else if (staleBuild) {
        console.log(
          `目前 GGPK 仍是舊版（PoE 2 ${staleBuild}）。不會還原舊備份，以免擋住官方更新。` +
          '請讓官方客戶端完成更新後再按繁中。');
      } else {
        if (archiveLooksLocalized(active)) {
          throw new Error('目前 GGPK 像是繁中套用狀態，但缺少可驗證的還原紀錄。請使用官方啟動器修復遊戲檔。');
        }
        console.log(`目前安裝已是英文（PoE 2 ${build}）。不會還原舊版備份。`);
      }
      if (launch) launchGame(directory, locale, false);
      return;
    }
    previousReceipt = found?.receipt;
    const receiptMode = found?.receipt?.patchMode;
    // Treat missing patchMode as legacy full/narrow english-slot overlays.
    const outdatedCharacterPatch = patchMode === 'english-slot-filter-safe' && found !== undefined &&
      found.receipt.preservedCharacterTable !== true;
    const previousCustom = found?.receipt?.customEffects;
    const sameCustom = customEffects
      ? previousCustom?.version === customEffectsVersion && Array.isArray(previousCustom.options) &&
        previousCustom.options.join(',') === customEffects.join(',')
      : previousCustom === undefined;
    const sameEffects = sameCustom &&
      (found?.receipt?.effectsOptimization ?? 0) === (optimizeEffects ? effectsVersion : 0);
    const outdatedJapaneseFonts = patchMode === 'japanese-slot' && found !== undefined &&
      receiptMode === 'japanese-slot' && found.receipt.japaneseFontFix !== japaneseFontVersion;
    const compatiblePatch = sameEffects && !outdatedCharacterPatch && !outdatedJapaneseFonts && (receiptMode === patchMode ||
      (patchMode === 'english-slot-filter-safe' && receiptMode === undefined && found?.receipt?.format === 2 &&
        Array.isArray(found.receipt.preservedFilterTables) &&
        [...preserveEnglishForFilters].every(name => found.receipt.preservedFilterTables.includes(name))));
    if (found?.receipt.format === 2 && compatiblePatch) {
      if (found.original && revisionAt(join(directory, found.receipt.localized.name))) {
        switchSnapshot(directory, active, build, current, found.receipt.original, found.receipt.localized);
        removeSupersededBackups(directory, found.receipt.original.name);
        console.log(`已換上這個版本先前驗證的繁中 GGPK（${patchModes[patchMode].label}）。`);
        if (mode === 'play' && launch) launchGame(directory, playLocale, true);
        return;
      }
      if (found.localized) {
        removeSupersededBackups(directory, found.receipt.original.name);
        console.log(`目前的 GGPK 已是這個版本的繁中版（${patchModes[patchMode].label}）。`);
        if (mode === 'play' && launch) launchGame(directory, playLocale, true);
        return;
      }
    }
    if (found?.localized) {
      const { receipt } = found;
      if (!revisionAt(join(directory, receipt.original.name))) {
        throw new Error('找不到原始 GGPK 備份。請先在啟動器選擇「還原原版（更新遊戲用）」，或使用官方啟動器修復遊戲檔。');
      }
      switchSnapshot(directory, active, build, current, receipt.localized, receipt.original);
      if (!sameEffects || receiptMode !== patchMode || outdatedJapaneseFonts) pendingSwitch = { directory, active, build, receipt };
      if (outdatedJapaneseFonts) {
        console.log('偵測到舊版日文全中文化，已先還原；將重新套用並加入繁中字型，以避免顯示文字時閃退。');
        previousReceipt = receipt;
      } else if (outdatedCharacterPatch && receiptMode === patchMode) {
        console.log('偵測到舊版繁中補丁，已先還原；將重新套用並保留英文職業資料，以避免怪物職業錯誤。');
        previousReceipt = receipt;
      } else if (!compatiblePatch) {
        if (!sameEffects && receiptMode === patchMode) {
          console.log(`切換至${customEffects ? '中文化＋自訂特效優化' : optimizeEffects ? '中文化＋特效優化' : '中文化'}，已先還原；將從原始檔重新套用。`);
        } else {
          const from = receiptMode ?? 'legacy-english-slot';
          console.log(`偵測到不同補丁模式（${from} → ${patchMode}），已先還原；將重新套用 ${patchModes[patchMode].label}。`);
        }
        previousReceipt = receipt;
      }
    }
  }

  console.log(`正在檢查 PoE 2 ${build} 的 GGPK（模式 ${patchMode}）。`);
  const plan = planArchive(active, mode !== 'check', mode !== 'check' && !previousReceipt, optimizeEffects, mode === 'check');
  if (previousReceipt && !matchesSnapshot(plan, previousReceipt.original)) {
    throw new Error('準備套用時 GGPK 已變動。請確認遊戲與工具皆已關閉，再重新執行。');
  }
  unchanged(active, plan.revision);
  reportPlan(plan, mode);
  const coverage = planCoverage(plan);
  const pairLabel = planPairLabel();
  if (plan.redirects === 0 && plan.descriptionChanges === 0 && plan.fontChanges === 0) {
    if ((optimizeEffects || customEffects) && mode !== 'check') {
      throw new Error('目前 GGPK 已是繁中，但缺少可驗證的還原紀錄，無法套用特效優化。請使用官方啟動器修復遊戲檔。');
    }
    console.log(`${pairLabel}語系已套用繁中（${patchModes[patchMode].label}）。已驗證 ${coverage}`);
    if (mode === 'play' && launch) launchGame(directory, playLocale, true);
    return;
  }
  if (mode === 'check') {
    console.log(`已驗證 ${coverage}`);
    console.log(`待重導 ${plan.redirects} 個${pairLabel}資源，並更新 ${plan.descriptionChanges} 個共用說明檔。`);
    return;
  }
  const digest = applyChanges(directory, active, build, plan, previousReceipt?.locale ?? readOriginalLanguage(directory));
  pendingSwitch = undefined;
  console.log(`繁中已套用到${pairLabel}語系（${patchModes[patchMode].label}）。已驗證 ${coverage}`);
  if (plan.fallback > 0) console.log(`官方包內有 ${plan.fallback} 段共用說明缺少繁中譯文。`);
  console.log(`新版索引 SHA-256 ${digest}`);
  if (mode === 'play' && launch) launchGame(directory, playLocale, true);
}

try {
  main(process.argv.slice(2));
} catch (error) {
  console.error(`套用工具已停止。${error.message}`);
  if (pendingSwitch) {
    try {
      const { directory, active, build, receipt } = pendingSwitch;
      const current = fingerprint(active);
      if (readBuild(directory) === build && matchesSnapshot(current, receipt.original)) {
        switchSnapshot(directory, active, build, current, receipt.original, receipt.localized);
        console.error('已恢復切換前的繁中模式。');
      }
    } catch (rollbackError) {
      console.error(`無法恢復切換前的模式。${rollbackError.message}`);
    }
  }
  process.exitCode = 1;
}
