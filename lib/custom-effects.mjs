import { effectCategory, emitterScore, isFloorEffect, parsePet, reducePet, serializePet } from './effects.mjs';
import { additionalEffectOptions, additionalOptionsFor, transformAdditionalEffect } from './additional-effects.mjs';

export const customEffectsVersion = 3;

export const customEffectOptions = {
  delirium: '關閉譫妄迷霧',
  blood: '減少血跡噴濺',
  bloom: '關閉泛光（Bloom）',
  environment: '關閉環境微粒與天氣',
  darkness: '關閉地城暗角與暗霧（Darkness）',
  ...additionalEffectOptions,
  floors: '減少地面效果',
  basic: '基本技能特效優化',
  skills: '技能粒子只保留主要輪廓',
};

export function parseCustomEffects(value) {
  const parts = String(value ?? '').split(',').map(part => part.trim());
  if (parts.length === 0 || parts.some(part => !Object.hasOwn(customEffectOptions, part))) {
    throw new Error(`自訂特效選項無效（可用：${Object.keys(customEffectOptions).join(',')}）`);
  }
  if (parts.includes('basic') && parts.includes('skills')) {
    throw new Error('基本技能特效優化與只保留主要輪廓只能選擇一種');
  }
  return Object.keys(customEffectOptions).filter(key => parts.includes(key));
}

const emptyPet = Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from('0', 'utf16le')]);
const normalize = path => path.replaceAll('\\', '/').toLowerCase();

function decodeText(data) {
  let encoding = 'utf8';
  let bom = 0;
  if (data[0] === 0xff && data[1] === 0xfe) {
    encoding = 'utf16le';
    bom = 2;
  } else if (data[0] === 0xef && data[1] === 0xbb && data[2] === 0xbf) {
    bom = 3;
  } else if (data.length >= 2 && data.length % 2 === 0 && data[0] !== 0 && data[1] === 0) {
    encoding = 'utf16le';
  }
  const text = data.subarray(bom).toString(encoding);
  const encode = value => Buffer.concat([data.subarray(0, bom), Buffer.from(value, encoding)]);
  if (!encode(text).equals(data)) throw new Error('Unsupported text encoding');
  return { text, encode };
}

function editText(data, edit) {
  const { text, encode } = decodeText(data);
  const result = edit(text);
  if (typeof result !== 'string') throw new Error('Invalid text transformation');
  return result === text ? data : encode(result);
}

// Find named blocks in animated objects, ignoring braces inside quoted values.
function objectBlocks(text, start = 0, end = text.length) {
  const blocks = [];
  let depth = 0;
  let current = null;
  for (let i = start; i < end; i++) {
    const ch = text[i];
    if (ch === '"' || ch === "'") {
      const quote = ch;
      i++;
      while (i < end && text[i] !== quote) {
        if (text[i] === '\\') i++;
        i++;
      }
      if (i >= end) throw new Error('Unterminated object string');
      continue;
    }
    if (ch === '/' && text[i + 1] === '/') {
      const newline = text.indexOf('\n', i + 2);
      if (newline < 0 || newline >= end) break;
      i = newline;
      continue;
    }
    if (ch === '/' && text[i + 1] === '*') {
      const close = text.indexOf('*/', i + 2);
      if (close < 0 || close + 2 > end) throw new Error('Unterminated object comment');
      i = close + 1;
      continue;
    }
    if (ch === '{') {
      if (depth === 0) {
        const before = text.slice(Math.max(start, i - 120), i);
        const name = before.match(/([A-Za-z_][A-Za-z0-9_]*)\s*$/)?.[1] ?? '';
        current = { name, open: i, close: -1 };
      }
      depth++;
    } else if (ch === '}') {
      depth--;
      if (depth < 0) throw new Error('Unbalanced animated object');
      if (depth === 0) {
        current.close = i;
        blocks.push(current);
        current = null;
      }
    }
  }
  if (depth !== 0) throw new Error('Unbalanced animated object');
  return blocks;
}

function editObject(text, clientNames, topNames = []) {
  const client = new Set(clientNames);
  const top = new Set(topNames);
  const edits = [];
  for (const block of objectBlocks(text)) {
    if (top.has(block.name)) edits.push(block);
    else if (block.name === 'client') {
      for (const child of objectBlocks(text, block.open + 1, block.close)) {
        if (client.has(child.name)) edits.push(child);
      }
    }
  }
  let result = text;
  for (const block of edits.sort((a, b) => b.open - a.open)) {
    if (text.slice(block.open + 1, block.close).trim() === '') continue;
    result = result.slice(0, block.open + 1) + result.slice(block.close);
  }
  return result;
}

function clientBlock(text, name) {
  const values = [];
  for (const block of objectBlocks(text)) {
    if (block.name !== 'client') continue;
    for (const child of objectBlocks(text, block.open + 1, block.close)) {
      if (child.name === name) values.push(text.slice(child.open + 1, child.close));
    }
  }
  return values.join('\n');
}

const deliriumObjects = new Map([
  ['metadata/effects/environment/league_affliction/fogattachment.ao',
    { client: ['AnimatedRender', 'FixedMesh', 'ParticleEffects'], top: ['AttachedAnimatedObject'] }],
  ['metadata/effects/environment/league_affliction/fogattachment_debug.ao',
    { client: ['AnimatedRender', 'FixedMesh', 'ParticleEffects'], top: ['AttachedAnimatedObject'] }],
  ['metadata/effects/environment/league_affliction/ashes.ao',
    { client: ['ParticleEffects', 'WindEvents'], top: [] }],
  ['metadata/effects/weather_attachments/league_delirium/guidingfog.ao',
    { client: ['AnimatedRender', 'FixedMesh', 'ParticleEffects'], top: [] }],
  ['metadata/effects/spells/monsters_effects/league_delirium/fog_origin.ao',
    { client: ['ParticleEffects'], top: [] }],
]);
const deliriumParticles = new Set([
  'metadata/effects/spells/monsters_effects/league_delirium/fog_origin/fx/fog_start_01/line.pet',
  'metadata/particles/enviro_effects/league_affliction/weather/ashes/box.pet',
]);
const deliriumDirection = 'metadata/effects/weather_attachments/league_delirium/wind_stream_01.ao';

const indicator = /marker|indicator|telegraph|warning|danger|radius|outline|boundary|damagemarker/;
const gameplayEnvironment = /(?:^|[\/_])(?:chests?|strongbox(?:es)?|portals?|waypoints?|shrines?|traps?|labyrinth|markers?|indicators?|telegraphs?|warnings?|danger|loot|itemfilter|items?|quest|quests|transition|transitions|area_transition|doors?|levers?|switches|switch|mechanics|mechanisms|barriers?|runes?|essence|essences|rewards?|worldmaps?|endgame_world_map|character_select|gallowscharacterselection|login_screen|microtransactions|ui)(?:[\/_.\d-]|$)|telegraph|warning|indicator|waypoint|portal|strongbox|itemfilter|chest|door|unlock|loreobject|entrance|water_splash|footstep|hourglass|boss|firewall|signal|exploding|precursor|memory_fragment|_mtx(?:[\/_.]|$)/;
const leagueEnvironment = /(?:^|\/)(?:league[^/]*|leagues|breach|unstable_breach|abyss[^/]*|rituals?|delirium|affliction)(?:\/|$)/;
const ambientName = /dust|(?<!t)rain|snow|blizzard|fire|flame|ember|(?:^|[/_\d-])ash(?:es)?(?:[_\d./-]|$)|smoke|spark|torch|candle|brazier|campfire|bonfire|leaves|leaf|pollen|sand|motes?|insects?|flies|butterfly|butterflies|petals?|weather/;
const fireObject = /torch|brazier|campfire|candle|bonfire|fireplace|firepit|fire_pit/;

function isDelirium(path) {
  return deliriumObjects.has(path) || deliriumParticles.has(path) ||
    path.startsWith('metadata/effects/weather_attachments/league_delirium/') ||
    path.startsWith('metadata/effects/environment/league_affliction/') ||
    path.startsWith('metadata/particles/enviro_effects/league_affliction/');
}

function protectedEnvironment(path) {
  return gameplayEnvironment.test(path) || path.includes('/microtransactions/') ||
    path === deliriumDirection || path.startsWith('metadata/effects/weather_attachments/league_delirium/fx/wind_stream_01/');
}

export function isPlayerSkill(path) {
  if (!path.endsWith('.pet')) return false;
  if (/(?:^|\/)(?:monsters?_effects|monsters?|microtransactions|npc|portals?|player_portal|hit_and_blood|chests?|waypoints?)(?:\/|$)/.test(path) ||
      /telegraph|warning|danger|indicator|marker|signal(?:ing)?|corpseselection|\/ui[_/]/.test(path)) return false;
  if (/^metadata\/effects\/spells\/[^/]+\/.+\.pet$/.test(path)) {
    return !/^metadata\/effects\/spells\/(?:league[^/]*|breach|debuff_fx)\//.test(path);
  }
  if (/^metadata\/particles\/[^/]+\/.+\.pet$/.test(path)) {
    return !/^metadata\/particles\/(?:enviro_effects|doodads|monster[^/]*|level_up[^/]*|waterfall|misc|conditions|player_buff_effects|league[^/]*)\//.test(path);
  }
  return false;
}

function isBloodCandidate(path) {
  if (path.endsWith('.mat')) {
    return /^art\/particles\/hit_and_blood\/materials\/blood\/(?:blood_[sbp]_render|ondeath\/deathblood_render)\.mat$/.test(path);
  }
  if (!path.endsWith('.pet')) return false;
  if (/(?:^|\/)(?:microtransactions|ui|cinematic|worldmaps)(?:\/|$)/.test(path) ||
      /telegraph|warning|danger|indicator|marker/.test(path)) return false;
  return /^metadata\/(?:effects\/spells|particles|effects\/environment)\//.test(path) ||
    (path.startsWith('metadata/') && /blood|gore/.test(path));
}

function isEnvironmentParticle(path) {
  if (!path.endsWith('.pet') || protectedEnvironment(path) || isDelirium(path)) return false;
  if (['metadata/particles/dust_subtle.pet', 'metadata/particles/rainsparse.pet', 'metadata/particles/smallfire.pet'].includes(path)) return true;
  if (path.startsWith('metadata/effects/weather_attachments/')) {
    return !leagueEnvironment.test(path.slice('metadata/effects/weather_attachments/'.length));
  }
  if (/^metadata\/(?:particles\/enviro_effects|effects\/environment|particles\/doodads)\//.test(path)) {
    const parts = path.split('/');
    const local = parts.slice(Math.max(3, parts.length - 3)).join('/');
    return !leagueEnvironment.test(path) && ambientName.test(local);
  }
  if (path.startsWith('metadata/terrain/')) {
    const name = path.split('/').pop();
    return !leagueEnvironment.test(path) &&
      /torch|brazier|campfire|candle|bonfire|floating_dust|ambient_dust|falling_snow|ambient_rain/.test(name);
  }
  return false;
}

function isFireObject(path) {
  return path.endsWith('.ao') &&
    /^metadata\/(?:terrain\/doodads|effects\/environment)\//.test(path) &&
    fireObject.test(path.split('/').pop()) &&
    !protectedEnvironment(path) && !leagueEnvironment.test(path);
}

const postShader = 'shaders/postprocessuber.hlsl';
const bloomShader = 'shaders/bloomgather.hlsl';
const utilityShader = 'shaders/renderer/nodes/utilitynodes.ffx';

export function customEffectCandidate(path, options) {
  const selected = options instanceof Set ? options : new Set(options);
  if (additionalOptionsFor(path).some(option => selected.has(option))) return true;
  if (selected.has('league') && /^metadata\/effects\/weather_attachments\/.+\.ao$/.test(path) &&
      leagueEnvironment.test(path) && !isDelirium(path)) return true;
  if (selected.has('delirium') && (deliriumObjects.has(path) || deliriumParticles.has(path))) return true;
  if (selected.has('blood') && isBloodCandidate(path)) return true;
  if (selected.has('skills') && isPlayerSkill(path) && !isFloorEffect(path)) return true;
  if (selected.has('basic') && effectCategory(path) && !isFloorEffect(path)) return true;
  if (selected.has('floors') && isFloorEffect(path)) return true;
  if ((selected.has('bloom') || selected.has('darkness')) && path === postShader) return true;
  if (selected.has('bloom') && path === bloomShader) return true;
  if (selected.has('environment') && path === utilityShader) return true;
  if ((selected.has('bloom') || selected.has('environment') || selected.has('darkness')) &&
      /^metadata\/environmentsettings\/.+\.env$/.test(path)) return true;
  if (selected.has('environment') && (isEnvironmentParticle(path) || isFireObject(path))) return true;
  if ((selected.has('environment') || selected.has('darkness')) &&
      /^metadata\/effects\/weather_attachments\/.+\.ao$/.test(path)) return true;
  return false;
}

function replaceRequired(text, pattern, replacement) {
  const matches = text.match(new RegExp(pattern.source, pattern.flags.includes('g') ? pattern.flags : pattern.flags + 'g'));
  if (!matches || matches.length !== 1) throw new Error('Unsupported shader structure');
  return text.replace(pattern, replacement);
}

function encodePet(text) {
  return Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from(text, 'utf16le')]);
}

function disableParticles(data) {
  if (data.equals(emptyPet)) return { data, removed: 0 };
  const pet = parsePet(data);
  if (pet.emitters.length === 0) return { data, removed: 0 };
  return { data: emptyPet, removed: pet.emitters.length };
}

function outlineParticles(data, path) {
  if (data.equals(emptyPet)) return { data, removed: 0 };
  const pet = parsePet(data);
  const emitters = pet.emitters;
  if (emitters.length < 2) return { data, removed: 0 };
  const visible = emitters.map((e, i) => i).filter(i => emitters[i].visible && !emitters[i].disabled);
  if (visible.length === 0) return { data, removed: 0 };

  const best = list => list.reduce((a, b) =>
    a < 0 || emitterScore(emitters[b]) > emitterScore(emitters[a]) ? b : a, -1);
  const area = e => /ring|aoe|radius|outline|boundary|circle|decal|groundzone/.test(e.label) &&
    !/distort|shimmer|blur/.test(e.label);
  const bodies = visible.filter(i => !area(emitters[i]));
  const core = best(bodies.length ? bodies : visible);
  const keep = new Set([core]);

  const boundary = best(visible.filter(i => area(emitters[i])));
  if (boundary >= 0) keep.add(boundary);
  for (const i of visible) {
    if (indicator.test(emitters[i].label)) keep.add(i);
  }

  // Preserve a separate conditional layer only when the main layer cannot represent it.
  if (emitters[core].conditional) {
    const alternatives = visible.filter(i => !emitters[i].conditional);
    if (alternatives.length) keep.add(best(alternatives));
  }
  if (!emitters[core].continuous) {
    const continuous = visible.filter(i => emitters[i].continuous || emitters[i].persistent);
    if (continuous.length && !continuous.some(i => keep.has(i))) keep.add(best(continuous));
  }
  // A delayed phase can be the actual attack after a preparation effect.
  const delayed = visible.filter(i => emitters[i].delay > 0.15 &&
    !/spark|ember|smoke|dust|debris|flash|flare|distort|blur/.test(emitters[i].label));
  if (delayed.length && !delayed.some(i => keep.has(i)) && emitters[core].delay <= 0.15) {
    keep.add(best(delayed));
  }

  const removed = emitters.length - keep.size;
  if (removed === 0) return { data, removed: 0 };
  const output = serializePet(pet, keep);
  const verified = parsePet(output);
  const expected = emitters.filter((_, i) => keep.has(i)).map(e => e.raw);
  if (verified.version !== pet.version || verified.emitters.length !== expected.length ||
      verified.emitters.some((e, i) => e.raw !== expected[i])) {
    throw new Error(`Particle round-trip verification failed for ${path}`);
  }
  return { data: output, removed };
}

const bloodFactor = 0.3;
const rounded = value => Number(value.toFixed(4));

function bloodEmitter(e, path) {
  const label = e.label.toLowerCase();
  if (indicator.test(label)) return false;
  if (/lava|water|mud|oil|ectoplasm|pus|verisium/.test(label.split(' ')[0])) return false;
  const explicit = /blood|gore/.test(label);
  if (!explicit) return false;
  if (path.startsWith('metadata/effects/spells/hit_and_blood/')) return true;
  // In skill effects, reduce splashes and droplets while retaining the skill's main shape.
  if (/splash|splat|spray|spurt|droplet|drops?|drip|mist|gib|gore|pool|decal|stain/.test(label)) return true;
  if (/(?:^|\/)[^/]*(?:blood|gore)[^/]*(?:splash|splat|spray|spurt|burst|drip|death|hit)[^/]*\.pet$/.test(path)) return true;
  return /(?:^|\/)(?:death|ondeath|on_death|blood_types|gibs|gore)(?:\/|$)/.test(path);
}

function reduceCpuCurve(line, key, factor) {
  const match = line.match(new RegExp(`^([ \\t]*${key}[ \\t]+)([^\\r\\n]*)(\\r?)$`));
  if (!match) return line;
  const tokens = match[2].trim().split(/\s+/);
  let start;
  let count;
  if (tokens.length >= 2 && tokens[0] === '1' && /^\d+$/.test(tokens[1]) &&
      tokens.length === 2 + Number(tokens[1]) * 3) {
    start = 2;
    count = Number(tokens[1]);
  } else if (tokens.length >= 1 && /^\d+$/.test(tokens[0]) &&
      tokens.length === 1 + Number(tokens[0]) * 3) {
    start = 1;
    count = Number(tokens[0]);
  } else return line;
  for (let i = 0; i < count; i++) {
    const index = start + i * 3 + 1;
    const value = Number(tokens[index]);
    if (!Number.isFinite(value)) return line;
    if (value > 0) tokens[index] = String(rounded(value * factor));
  }
  return match[1] + tokens.join(' ') + match[3];
}

function reduceBlood(data, path) {
  if (data.equals(emptyPet)) return data;
  const pet = parsePet(data);
  let text = pet.text;
  let changed = false;
  const generic = path.startsWith('metadata/effects/spells/hit_and_blood/');
  for (const e of [...pet.emitters].reverse()) {
    if (!e.visible || e.disabled || !bloodEmitter(e, path)) continue;
    let raw = e.raw;
    if (e.kind === 'gpu') {
      const g = JSON.parse(e.raw);
      let reduced = false;
      if (g.use_pps === true && g.particles_per_second && Array.isArray(g.particles_per_second.points)) {
        for (const point of g.particles_per_second.points) {
          if (typeof point.value === 'number' && point.value > 0) {
            point.value = rounded(point.value * bloodFactor);
            reduced = true;
          }
        }
        if (typeof g.particles_per_second.variance === 'number') {
          g.particles_per_second.variance = rounded(g.particles_per_second.variance * bloodFactor);
        }
      } else {
        for (const key of ['particles_count', 'particles_count_min', 'particles_count_max']) {
          if (typeof g[key] === 'number' && g[key] > 1) {
            g[key] = Math.max(1, Math.round(g[key] * bloodFactor));
            reduced = true;
          }
        }
      }
      if (!reduced && generic) {
        const chance = typeof g.emit_chance === 'number' ? g.emit_chance : 100;
        if (chance > 0) {
          g.emit_chance = rounded(chance * bloodFactor);
          reduced = true;
        }
      }
      if (reduced) raw = JSON.stringify(g, null, 4);
    } else {
      raw = raw.split('\n').map(line => reduceCpuCurve(line, 'particles_per_second', bloodFactor)).join('\n');
    }
    if (raw !== e.raw) {
      text = text.slice(0, e.start) + raw + text.slice(e.end);
      changed = true;
    }
  }
  if (!changed) return data;
  const output = encodePet(text);
  if (parsePet(output).emitters.length !== pet.emitters.length) throw new Error('Blood particle verification failed');
  return output;
}

function reduceBloodMaterial(data) {
  return editText(data, text => {
    const material = JSON.parse(text);
    let changed = false;
    for (const graph of material.graphinstances ?? []) {
      for (const parameter of graph.custom_parameters ?? []) {
        if (!['Damage-Based Blood Amount Multiplier', 'Trail Width'].includes(parameter.name)) continue;
        for (const entry of parameter.parameters ?? []) {
          if (Array.isArray(entry.value) && entry.value.every(v => typeof v === 'number')) {
            entry.value = entry.value.map(v => rounded(v * (parameter.name === 'Trail Width' ? 0.6 : 0.3)));
            changed = true;
          }
        }
      }
    }
    return changed ? JSON.stringify(material, null, 4) : text;
  });
}

// Edit individual JSON properties without reserializing environment files,
// including official files that contain trailing commas.
function editJsonProperties(text, edit) {
  let pos = 0;
  const edits = [];
  const space = () => { while (pos < text.length && /\s/.test(text[pos])) pos++; };
  function string() {
    const start = pos++;
    while (pos < text.length) {
      if (text[pos] === '\\') pos += 2;
      else if (text[pos++] === '"') return JSON.parse(text.slice(start, pos));
    }
    throw new Error('Unterminated environment string');
  }
  function value(keys) {
    space();
    const start = pos;
    if (text[pos] === '{') {
      pos++;
      space();
      while (text[pos] !== '}') {
        if (text[pos] !== '"') throw new Error('Invalid environment object');
        const keyStart = pos;
        const key = string();
        space();
        if (text[pos++] !== ':') throw new Error('Invalid environment property');
        space();
        const valueStart = pos;
        value([...keys, key]);
        const replacement = edit([...keys, key], text.slice(valueStart, pos));
        if (replacement !== undefined) edits.push({ start: valueStart, end: pos, replacement, keyStart });
        space();
        if (text[pos] === ',') { pos++; space(); }
        else if (text[pos] !== '}') throw new Error('Invalid environment separator');
      }
      pos++;
    } else if (text[pos] === '[') {
      pos++;
      space();
      while (text[pos] !== ']') {
        value([...keys, '[]']);
        space();
        if (text[pos] === ',') { pos++; space(); }
        else if (text[pos] !== ']') throw new Error('Invalid environment array');
      }
      pos++;
    } else if (text[pos] === '"') {
      string();
    } else {
      while (pos < text.length && !/[\s,\]}]/.test(text[pos])) pos++;
      if (pos === start) throw new Error('Invalid environment value');
    }
  }
  value([]);
  space();
  if (pos !== text.length) throw new Error('Unexpected environment data');
  let result = text;
  let limit = text.length;
  for (const item of edits.sort((a, b) => b.start - a.start)) {
    if (item.end > limit) continue;
    result = result.slice(0, item.start) + item.replacement + result.slice(item.end);
    limit = item.start;
  }
  return result;
}

function environmentAttachments(text) {
  const result = [];
  for (const match of text.matchAll(/"(player_environment_ao2?|global_particle_effect)"\s*:\s*"([^"]+)"/g)) {
    result.push(normalize(JSON.parse(`"${match[2]}"`)));
  }
  return result;
}

function references(text, extension) {
  const result = [];
  const pattern = new RegExp(`metadata[/\\\\][^"'\\r\\n]*?\\.${extension}(?![a-z0-9_])`, 'gi');
  for (const match of text.matchAll(pattern)) result.push(normalize(match[0]));
  return result;
}

function isFogObject(path, text) {
  if (!/screenspaceweathereffect\.fmt/i.test(text)) return false;
  const name = path.split('/').pop();
  return /fog|dark|mist|vignette/.test(name) || /screenspacefog/i.test(text);
}

function environmentObjectAllowed(path) {
  return !protectedEnvironment(path) && !isDelirium(path) &&
    !leagueEnvironment.test(path) &&
    !/monsters_effects|monster_effects/.test(path);
}

export function collectCustomEffects(allPaths, options, visit) {
  const selected = new Set(options);
  const available = new Set(allPaths);
  const assets = new Map();
  const initial = [...available].filter(path => customEffectCandidate(path, selected));
  visit(initial, (path, data) => assets.set(path, data));

  const weatherObjects = new Set();
  const weatherParticles = new Set();
  if (selected.has('environment') || selected.has('darkness')) {
    let queue = [];
    const seen = new Set();
    const addObject = path => {
      if (!available.has(path) || seen.has(path)) return;
      seen.add(path);
      queue.push(path);
    };
    for (const path of initial) {
      if (path.startsWith('metadata/effects/weather_attachments/') && path.endsWith('.ao')) addObject(path);
    }
    for (const [path, data] of assets) {
      if (!path.endsWith('.env')) continue;
      try {
        for (const ref of environmentAttachments(decodeText(data).text)) {
          if (ref.endsWith('.ao')) addObject(ref);
          else if (ref.endsWith('.pet') && available.has(ref) && !protectedEnvironment(ref) && !isDelirium(ref)) {
            weatherParticles.add(ref);
          }
        }
      } catch {
        // The transformation pass reports unsupported files.
      }
    }
    while (queue.length) {
      const missing = queue.filter(path => !assets.has(path));
      visit(missing, (path, data) => assets.set(path, data));
      const current = queue;
      queue = [];
      for (const path of current) {
        const data = assets.get(path);
        if (!data) continue;
        weatherObjects.add(path);
        try {
          const text = decodeText(data).text;
          for (const ref of references(text, 'ao')) {
            if (ref !== path && (ref.startsWith('metadata/effects/weather_attachments/') ||
                ref.startsWith('metadata/effects/environment/'))) addObject(ref);
          }
          if (environmentObjectAllowed(path)) {
            const particles = clientBlock(text, 'ParticleEffects');
            for (const ref of references(particles, 'pet')) {
              if (available.has(ref) && !protectedEnvironment(ref) && !isDelirium(ref) &&
                  !/^metadata\/(?:effects\/spells|particles\/monster_effects)\//.test(ref)) {
                weatherParticles.add(ref);
              }
            }
          }
        } catch {
          // Leave malformed objects for the transformation pass.
        }
      }
    }

    if (selected.has('environment')) {
      const fireObjects = initial.filter(isFireObject);
      for (const path of fireObjects) {
        const data = assets.get(path);
        if (!data) continue;
        try {
          for (const ref of references(clientBlock(decodeText(data).text, 'ParticleEffects'), 'pet')) {
            if (available.has(ref) && !protectedEnvironment(ref) && !isDelirium(ref) &&
                !/^metadata\/(?:effects\/spells|particles\/monster_effects)\//.test(ref) &&
                /fire|flame|ember|smoke|spark|torch|candle|brazier/.test(ref)) {
              weatherParticles.add(ref);
            }
          }
        } catch {
          // Reported during transformation.
        }
      }
      visit([...weatherParticles].filter(path => !assets.has(path)), (path, data) => assets.set(path, data));
    }
  }
  const leagueParticles = new Set();
  if (selected.has('league')) {
    const queue = [...assets.keys()].filter(path => path.endsWith('.ao') &&
      path.startsWith('metadata/effects/weather_attachments/') && leagueEnvironment.test(path) && !isDelirium(path));
    const seen = new Set(queue);
    while (queue.length) {
      const path = queue.shift();
      const data = assets.get(path);
      if (!data) continue;
      try {
        const text = decodeText(data).text;
        for (const ref of references(clientBlock(text, 'ParticleEffects'), 'pet')) {
          if (available.has(ref) && /^metadata\/(?:effects\/(?:environment|weather_attachments)|particles\/enviro_effects)\//.test(ref)) {
            leagueParticles.add(ref);
          }
        }
        const children = references(text, 'ao').filter(ref => available.has(ref) && !seen.has(ref) &&
          ref.startsWith('metadata/effects/weather_attachments/') && leagueEnvironment.test(ref) && !isDelirium(ref));
        for (const ref of children) { seen.add(ref); queue.push(ref); }
        const missing = children.filter(ref => !assets.has(ref));
        if (missing.length) visit(missing, (name, value) => assets.set(name, value));
      } catch {
        // Other independently selected league particles can still be processed.
      }
    }
    visit([...leagueParticles].filter(path => !assets.has(path)), (path, data) => assets.set(path, data));
  }
  return { assets, weatherObjects, weatherParticles, leagueParticles };
}

export function transformCustomEffect(data, path, options, context = {}) {
  const selected = options instanceof Set ? options : new Set(options);
  let output = data;
  let removed = 0;
  const applied = [];
  const errors = [];

  function apply(option, transform) {
    if (!selected.has(option)) return;
    try {
      const result = transform(output);
      const next = Buffer.isBuffer(result) ? result : result.data;
      if (!next.equals(output)) {
        output = next;
        applied.push(option);
        if (!Buffer.isBuffer(result)) removed += result.removed ?? 0;
      }
    } catch (error) {
      errors.push(`${path}: ${error.message}`);
    }
  }

  apply('delirium', current => {
    if (deliriumObjects.has(path)) {
      const spec = deliriumObjects.get(path);
      return editText(current, text => editObject(text, spec.client, spec.top));
    }
    if (deliriumParticles.has(path)) return disableParticles(current);
    return current;
  });

  apply('basic', current => {
    if (!effectCategory(path) || isFloorEffect(path) || context.shared?.has(path)) return current;
    return reducePet(current, path);
  });

  apply('skills', current => {
    if (current.equals(emptyPet) || !isPlayerSkill(path) || isFloorEffect(path) || context.shared?.has(path)) return current;
    return outlineParticles(current, path);
  });

  apply('floors', current => {
    if (current.equals(emptyPet) || !isFloorEffect(path) || context.shared?.has(path)) return current;
    if (effectCategory(path)) return reducePet(current, path);
    return outlineParticles(current, path);
  });

  apply('blood', current => {
    if (!isBloodCandidate(path) || current.equals(emptyPet)) return current;
    return path.endsWith('.mat') ? reduceBloodMaterial(current) : reduceBlood(current, path);
  });

  apply('bloom', current => {
    if (path === postShader) {
      return editText(current, text => replaceRequired(text,
        /float3\s+bloom\s*=\s*SAMPLE_TEX2DLOD\(\s*bloom_sampler\s*,[^;]+\)\.rgb\s*;/,
        'float3 bloom = float3(0.0f, 0.0f, 0.0f);'));
    }
    if (path === bloomShader) {
      return editText(current, text => replaceRequired(text,
        /return\s+res\s*\/\s*\(total_weight\s*\+\s*1e-7f\)\s*;/,
        'return float4(0.0f, 0.0f, 0.0f, 0.0f);'));
    }
    if (path.endsWith('.env')) {
      return editText(current, text => editJsonProperties(text, (keys, value) => {
        if (keys.length === 2 && keys[0] === 'post_processing' &&
            ['bloom_intensity', 'hdr_bloom_intensity'].includes(keys[1]) && Number(value) !== 0) return '0.0';
      }));
    }
    return current;
  });

  apply('environment', current => {
    if (path.endsWith('.env')) {
      return editText(current, text => editJsonProperties(text, (keys, value) => {
        const key = keys.join('.');
        if ((key === 'rain.rain_intensity' || key === 'rain.rain_amount' || key === 'clouds.clouds_intensity') &&
            Number.isFinite(Number(value)) && Number(value) !== 0) return '0.0';
        if (key === 'area.global_particle_effect' && value.startsWith('"')) {
          const ref = normalize(JSON.parse(value));
          if (ref && !protectedEnvironment(ref) && !isDelirium(ref) &&
              !ref.startsWith('metadata/effects/spells/monsters_effects/')) return '""';
        }
      }));
    }
    if (path === utilityShader) {
      return editText(current, text => {
        const start = text.indexOf('FRAGMENT ScreenspaceRain');
        if (start < 0) throw new Error('Unsupported rain shader');
        const end = text.indexOf('}}', start);
        if (end < 0) throw new Error('Unsupported rain shader');
        const block = text.slice(start, end);
        const changed = replaceRequired(block, /out_color\s*=\s*RaymarchRainColor\([^;]+\)\s*;/,
          'out_color = float4(0.0f, 0.0f, 0.0f, 0.0f);');
        return text.slice(0, start) + changed + text.slice(end);
      });
    }
    if (path.endsWith('.pet')) {
      if (context.shared?.has(path)) return current;
      if (isEnvironmentParticle(path) || context.weatherParticles?.has(path)) return disableParticles(current);
      return current;
    }
    if (path.endsWith('.ao')) {
      if (context.weatherObjects?.has(path) && environmentObjectAllowed(path)) {
        return editText(current, text => {
          const names = ['ParticleEffects'];
          const mesh = clientBlock(text, 'FixedMesh');
          const name = path.split('/').pop();
          if (/rain|snow|dust|ember|sand|ash|leaves/.test(name) && !/fog/.test(name) &&
              mesh.trim() && !/screenspaceweathereffect\.fmt/i.test(mesh)) {
            names.push('FixedMesh', 'AnimatedRender');
          }
          return editObject(text, names);
        });
      }
    }
    return current;
  });

  apply('darkness', current => {
    if (path === postShader) {
      return editText(current, text => replaceRequired(text, /if\s*\(\s*vignette_enable\s*\)/, 'if( 0 )'));
    }
    if (path.endsWith('.env')) {
      // Preserve Delirium-specific environment settings unless that option is selected separately.
      if (/delirium|affliction/.test(path)) return current;
      return editText(current, text => editJsonProperties(text, (keys, value) => {
        if (keys.length === 2 && keys[0] === 'screenspace_fog' && keys[1] === 'ssf_color_alpha' &&
            Number.isFinite(Number(value)) && Number(value) !== 0) return '0.0';
      }));
    }
    if (path.endsWith('.ao') && context.weatherObjects?.has(path) && !isDelirium(path)) {
      return editText(current, text => {
        if (!isFogObject(path, text)) return text;
        // Boss and league overlays can communicate gameplay states.
        if (/monsters_effects|monster_effects/.test(path) || leagueEnvironment.test(path)) return text;
        return editObject(text, ['AnimatedRender', 'FixedMesh']);
      });
    }
    return current;
  });

  for (const option of additionalOptionsFor(path, context)) {
    if (!selected.has(option)) continue;
    apply(option, current => transformAdditionalEffect(current, path, option,
      { ...context, selected, applied: [...applied] }, { editObject, clientBlock }));
  }

  return { data: output, removed, applied, errors: [...new Set(errors)] };
}
