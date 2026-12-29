// Generates names.json for the price checker. The game archive is only read.
// Usage: runtime/node price-check/build-names.mjs [path to Content.ggpk]
import fs from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = dirname(here);
const userAgent = 'PoE2-Mac-ZhHant-PriceCheck/0.1 (+https://github.com/vanterx-re/poe2-mac-zh-hant)';

function defaultArchive() {
  const game = join(homedir(), 'Library/Application Support/Path of Exile 2');
  // The backup still has the original Japanese and English tables.
  const backup = fs.readdirSync(game)
    .filter((name) => /^Content\.ggpk\.before-zh-Hant-\d+-\w+$/.test(name))
    .map((name) => join(game, name))
    .sort((a, b) => fs.statSync(b).mtimeMs - fs.statSync(a).mtimeMs)[0];
  return backup ?? join(game, 'Content.ggpk');
}

// apply.mjs runs on import, so load only its reader functions.
async function loadReaders() {
  const source = fs.readFileSync(join(root, 'apply.mjs'), 'utf8');
  const end = source.indexOf('function planArchive(');
  if (end < 0) throw new Error('apply.mjs layout changed');
  const temporary = join(root, `.price-check-readers-${process.pid}.mjs`);
  fs.writeFileSync(temporary, `${source.slice(0, end)}
export { withArchive, loadIndex, locateAssets, readIndexedAsset, tableLayout, tableString };
`);
  try {
    return await import(pathToFileURL(temporary).href);
  } finally {
    fs.unlinkSync(temporary);
  }
}

async function getJson(url) {
  const response = await fetch(url, { headers: { 'User-Agent': userAgent } });
  if (!response.ok) throw new Error(`${url}: HTTP ${response.status}`);
  return response.json();
}

const archive = process.argv[2] ?? defaultArchive();
const readers = await loadReaders();
const UNIQUE_WORDLIST = 6;
const bases = [];
const uniqueWords = [];
const classes = {};

readers.withArchive(archive, () => {
  const index = readers.loadIndex();
  const languages = ['', 'traditional chinese/', 'japanese/'];
  const paths = ['baseitemtypes', 'words', 'itemclasses']
    .flatMap((name) => languages.map((language) => `data/balance/${language}${name}.datcl64`));
  const located = readers.locateAssets(index, paths, false);
  const cache = new Map();
  const open = (name, language) => {
    const entry = located.get(`data/balance/${language}${name}.datcl64`);
    if (entry === undefined) throw new Error(`Missing ${language}${name}`);
    const asset = readers.readIndexedAsset(index, entry, cache);
    const layout = readers.tableLayout(asset);
    return {
      rows: layout.rows,
      text: (row, column) => (readers.tableString(asset, row, layout, column) ?? '').trim(),
      int: (row, column) => asset.readInt32LE(4 + row * layout.rowBytes + column),
    };
  };
  const [baseEn, baseZh, baseJa] = languages.map((language) => open('baseitemtypes', language));
  for (let row = 0; row < baseEn.rows; row++) {
    const en = baseEn.text(row, 32);
    if (en) bases.push([en, baseZh.text(row, 32), baseJa.text(row, 32)]);
  }
  const wordsZh = open('words', 'traditional chinese/');
  const wordsJa = open('words', 'japanese/');
  for (let row = 0; row < wordsZh.rows; row++) {
    if (wordsZh.int(row, 0) !== UNIQUE_WORDLIST) continue;
    const en = wordsZh.text(row, 4);
    if (en) uniqueWords.push([en, wordsZh.text(row, 48), wordsJa.text(row, 48)]);
  }
  const [classEn, classZh, classJa] = languages.map((language) => open('itemclasses', language));
  for (let row = 0; row < classEn.rows; row++) {
    const en = classEn.text(row, 8);
    for (const name of [en, classZh.text(row, 8), classJa.text(row, 8)]) if (name) classes[name] = en;
  }
});

const items = await getJson('https://www.pathofexile.com/api/trade2/data/items');
const uniqueBases = {};
const tradeTypes = new Set();
for (const group of items.result) {
  for (const entry of group.entries) {
    if (entry.name && entry.flags?.unique) (uniqueBases[entry.name] ??= []).push(entry.type);
    else if (entry.type) tradeTypes.add(entry.type);
  }
}
const chineseStats = await getJson('https://pathofexile.tw/api/trade2/data/stats');
const stats = [];
for (const group of chineseStats.result) {
  if (group.id === 'sanctum') continue;
  for (const entry of group.entries) stats.push([entry.id, entry.text]);
}
// The Taiwanese list lacks some rune modifiers. Borrow the text of the same stat from another group.
const englishStats = await getJson('https://www.pathofexile.com/api/trade2/data/stats');
const english = new Map(englishStats.result.flatMap((group) => group.entries.map((entry) => [entry.id, entry.text])));
const chinese = new Map(stats);
const tail = (id) => id.slice(id.indexOf('.') + 1);
const byText = new Map();
for (const [id, text] of stats) {
  if (english.has(id)) byText.set(`${tail(id)}|${english.get(id)}`, text);
}
for (const [id, text] of english) {
  const known = byText.get(`${tail(id)}|${text}`);
  if (id.startsWith('rune.') && !chinese.has(id) && known) stats.push([id, known]);
}

const seen = new Set();
const names = [];
const add = (kind, rows, accept) => {
  for (const [en, zh, ja] of rows) {
    const key = `${kind}|${en}|${zh}`;
    if (seen.has(key) || !accept(en)) continue;
    seen.add(key);
    names.push({ k: kind, en, zh, ja });
  }
};
add('u', uniqueWords, (en) => uniqueBases[en]);
add('b', bases, (en) => tradeTypes.has(en) || /^(Uncut|Omen|Rune|Essence)/.test(en));

const output = join(here, 'names.json');
fs.writeFileSync(output, JSON.stringify({ names, uniqueBases, classes, stats }));
const missing = Object.keys(uniqueBases).filter((name) => !names.some((n) => n.k === 'u' && n.en === name));
const missingTypes = [...tradeTypes].filter((type) => !names.some((n) => n.k === 'b' && n.en === type));
console.log({
  archive, uniques: names.filter((n) => n.k === 'u').length, bases: names.filter((n) => n.k === 'b').length,
  stats: stats.length, classes, missingUniques: missing, missingTypes: missingTypes.length,
  missingTypeSample: missingTypes.slice(0, 25), bytes: fs.statSync(output).size,
});
for (const en of ['Divine Orb', 'Goldrim', 'Headhunter', 'Felt Cap', 'Mageblood']) console.log(names.filter((n) => n.en === en));
