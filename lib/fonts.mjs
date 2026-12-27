export const japaneseFontVersion = 1;
export const japaneseUISettings = 'metadata/ui/uisettings.japanese.xml';
export const chineseFont = 'art/2dart/fonts/notosanscjktc-regular.ttf';

const chineseTypeface = 'Noto Sans CJK TC';

function attribute(tag, name) {
  return tag.match(new RegExp(`\\b${name}\\s*=\\s*"([^"]*)"`, 'i'))?.[1];
}

function withFonts(tag, preferred) {
  const current = attribute(tag, 'fonts');
  if (current === undefined) throw new Error('日文字型設定缺少備用字型清單，已停止套用。');
  const fonts = [];
  for (const font of [...preferred, ...current.split(',').map(value => value.trim())]) {
    if (font && !fonts.includes(font)) fonts.push(font);
  }
  return tag.replace(/\bfonts\s*=\s*"[^"]*"/i, () => `fonts="${fonts.join(',')}"`);
}

export function addChineseFonts(asset) {
  const utf16 = asset[0] === 0xff && asset[1] === 0xfe;
  const utf8Bom = asset[0] === 0xef && asset[1] === 0xbb && asset[2] === 0xbf;
  const bomLength = utf16 ? 2 : utf8Bom ? 3 : 0;
  const encoding = utf16 ? 'utf16le' : 'utf8';
  const original = asset.subarray(bomLength).toString(encoding);
  const encode = text => Buffer.concat([asset.subarray(0, bomLength), Buffer.from(text, encoding)]);
  if (!encode(original).equals(asset)) throw new Error('無法讀取日文字型設定，已停止套用。');

  const parts = original.split(/(<!--[\s\S]*?-->)/g);
  const active = parts.filter((_, i) => i % 2 === 0).join('');
  const installed = [...active.matchAll(/<InstalledFont\b[^>]*>/gi)].map(match => match[0]);
  const chineseInstalled = installed.some(tag =>
    attribute(tag, 'typeface') === chineseTypeface &&
    attribute(tag, 'value')?.replaceAll('\\', '/').toLowerCase() === chineseFont);
  const cjk = [...active.matchAll(/<FallbackFont\b[^>]*>/gi)]
    .map(match => match[0]).filter(tag => attribute(tag, 'ranges') === 'CJK');
  const any = [...active.matchAll(/<FallbackFont\b[^>]*>/gi)]
    .map(match => match[0]).filter(tag => attribute(tag, 'ranges') === 'Any');
  const root = active.match(/<Props\b[^>]*\bid\s*=\s*"PathOfExile"[^>]*>/i);
  if (cjk.length !== 1 || any.length > 1 || !root || root[0].endsWith('/>')) {
    throw new Error('這個遊戲版本的日文字型設定格式不同，無法加入繁中字型，已停止套用。');
  }

  const newline = original.includes('\r\n') ? '\r\n' : '\n';
  let rootUpdated = false;
  const result = parts.map((part, i) => {
    if (i % 2 === 1) return part;
    let text = part.replace(/<Font\b[^>]*>/gi, tag =>
      tag.replace(/\btypeface\s*=\s*"Koruri Regular"/i, `typeface="${chineseTypeface}"`));
    text = text.replace(/<FallbackFont\b[^>]*>/gi, tag => {
      const ranges = attribute(tag, 'ranges');
      if (ranges !== 'CJK' && ranges !== 'Any') return tag;
      return withFonts(tag, [chineseTypeface, 'Koruri Regular']);
    });
    if (!rootUpdated) {
      text = text.replace(/<Props\b[^>]*\bid\s*=\s*"PathOfExile"[^>]*>/i, tag => {
        rootUpdated = true;
        const additions = [];
        if (!chineseInstalled) {
          additions.push(`<InstalledFont id="NotoSansCJKTC" typeface="${chineseTypeface}" value="Art/2DArt/Fonts/NotoSansCJKtc-Regular.ttf"/>`);
        }
        if (any.length === 0) {
          additions.push(`<FallbackFont id="Any" ranges="Any" fonts="${chineseTypeface},Koruri Regular"/>`);
        }
        return tag + additions.map(line => `${newline}\t${line}`).join('');
      });
    }
    return text;
  }).join('');
  const data = encode(result);
  return { data, changed: !data.equals(asset) };
}
