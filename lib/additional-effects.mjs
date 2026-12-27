import { emitterScore, parsePet, serializePet } from './effects.mjs';

export const additionalEffectOptions = {
  cosmetics: '減少外觀特效',
  trails: '減少技能拖尾與裝飾模型',
  hits: '減少命中閃光與碎屑',
  distortion: '關閉畫面扭曲與模糊',
  league: '減少裂隙、深淵等玩法的環境裝飾',
  character: '減少角色增益與日常小效果',
  moderate: '溫和減少技能裝飾粒子',
  decals: '減少玩家技能的地面痕跡',
  vegetation: '減少場景裝飾草地與小植物',
  wind: '關閉玩家技能的風場效果',
  lights: '減少場景裝飾火光的動態光源',
};

const emptyPet = Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from('0', 'utf16le')]);
const postShader = 'shaders/postprocessuber.hlsl';
const cue = /marker|indicator|telegraph|warning|danger|radius|outline|boundary|damagemarker|toxic|poison.*(?:cloud|gas)|creepingfog/;
const area = /ring|aoe|radius|outline|boundary|circle|decal|groundzone/;
const decorative = /spark|ember|smoke|dust|debris|debri|mist|spray|distort|shimmer|shimer|blur|flash|flare|mote|leaves|ash(?:es)?[_.\d]|pebble/;
const excluded = /(?:^|\/)(?:monsters?_effects|monsters?|npc|portals?|town_portals|player_portal|waypoints?|chests?|ui|cinematics?|worldmaps?|endgame_world_map|character_select|hideout|playerstash)(?:\/|$)|telegraph|warning|indicator|marker|boss|arena|\/ui[_/]/;
const league = /(?:^|\/)(?:league[^/]*|leagues|breach[^/]*|unstable_breach|abyss[^/]*|rituals?|expedition[^/]*)(?:\/|$)/;

function decode(data) {
  let encoding = 'utf8', bom = 0;
  if (data[0] === 0xff && data[1] === 0xfe) { encoding = 'utf16le'; bom = 2; }
  else if (data[0] === 0xef && data[1] === 0xbb && data[2] === 0xbf) bom = 3;
  else if (data.length >= 2 && data.length % 2 === 0 && data[0] !== 0 && data[1] === 0) encoding = 'utf16le';
  const text = data.subarray(bom).toString(encoding);
  const encode = value => Buffer.concat([data.subarray(0, bom), Buffer.from(value, encoding)]);
  if (!encode(text).equals(data)) throw new Error('Unsupported text encoding');
  return { text, encode };
}

function edit(data, fn) {
  const { text, encode } = decode(data);
  const result = fn(text);
  return result === text ? data : encode(result);
}

function playerSkillPath(path) {
  const m = path.match(/^metadata\/(?:effects\/spells|particles)\/([^/]+)\/.+\.(?:pet|trl|ao)$/);
  if (!m || excluded.test(path) || /(?:^|\/)(?:dark_ritual|monster[^/]*|enemy[^/]*)(?:\/|$)/.test(path)) return false;
  return !/^(?:league[^/]*|breach[^/]*|abyss[^/]*|rituals?|debuff_fx|enviro_effects|environment_effects|doodads|waterfall|misc|conditions|player_buff_effects|level_up[^/]*|ground_effects[^/]*|grd_zones|target_ground|traps?[^/]*)$/.test(m[1]);
}

export function additionalOptionsFor(path, context = {}) {
  const result = [];
  if (path === postShader) return ['distortion'];
  const ext = path.slice(path.lastIndexOf('.') + 1);
  if (!['pet', 'trl', 'ao'].includes(ext)) return result;

  if (ext === 'pet' || ext === 'trl') {
    const cosmetic = path.match(/^metadata\/effects\/microtransactions\/([^/]+)\//);
    if (cosmetic && !excluded.test(path) &&
        !/^(?:hideout|town_portals|waypoint|playerstash)$/.test(cosmetic[1])) {
      result.push('cosmetics');
    } else if (ext === 'pet' && /^metadata\/items\/(?:armours|weapons)\//.test(path) && !excluded.test(path)) {
      result.push('cosmetics');
    }
  }

  if (playerSkillPath(path)) {
    if (ext === 'trl' || ext === 'ao') result.push('trails');
    else if (ext === 'pet' && !/\/(?:hit_and_blood|weapon_hit_fx)\//.test(path)) result.push('trails');
  }

  if (ext === 'pet') {
    if (/^metadata\/effects\/spells\/(?:hit_and_blood|weapon_hit_fx)\//.test(path) && !cue.test(path)) {
      result.push('hits');
    } else if (playerSkillPath(path) && !cue.test(path) && !league.test(path) &&
        !/monster|enemy|dark_ritual|atziri|boss/.test(path) &&
        /(?:^|[/_])(?:hit|hits|hitfx|impact|impacts|onhit)(?:[_\d./-]|$)/.test(path.split('/').slice(3).join('/'))) {
      result.push('hits');
    }

    if ((context.leagueParticles?.has(path) ||
        (/^metadata\/(?:effects\/(?:environment|weather_attachments)|particles\/enviro_effects)\//.test(path) && league.test(path))) &&
        !excluded.test(path) && !cue.test(path) && !/delirium|affliction|delerium/.test(path) &&
        !/portal|shrine|altar|beacon|direction|breadcrumb|toxic|hazard|lava|firewall|bloodwave|fissure|trap/.test(path)) {
      result.push('league');
    }

    if ((/^metadata\/(?:particles\/(?:player_buff_effects|player_auras|flask_effects|level_up[^/]*|gem_levelup|waterfall|buff)|effects\/(?:misc\/flask_effects|auras|environment\/(?:footsteps_four|water_splash))|effects\/spells\/(?:level_up_02|player_buff_effects|player_auras|reservation_activationsurge))\//.test(path) ||
         /^metadata\/particles\/masters\/level_up\//.test(path) ||
         (/^metadata\/(?:effects\/environment|particles\/enviro_effects|particles\/doodads)\//.test(path) &&
          /waterfall|water_splash|water_ripple|bubbleripple/.test(path))) &&
        !excluded.test(path) && !cue.test(path) && !/tomes\//.test(path)) {
      result.push('character');
    }
  }
  const safeSkill = playerSkillPath(path) && !cue.test(path) && !league.test(path) &&
    !/monster|enemy|atziri|dark_ritual|ground_effects|grd_zones|debuff|hazard|toxic|poison|gas_cloud/.test(path);
  if (safeSkill) {
    if (ext === 'pet') {
      if (!/\/(?:hit_and_blood|weapon_hit_fx)\//.test(path)) result.push('moderate');
      result.push('decals');
    } else if (ext === 'ao') {
      result.push('decals', 'wind');
    }
  }
  if (ext === 'ao' && vegetationPath(path)) result.push('vegetation');
  if (ext === 'ao' && decorativeLightPath(path)) result.push('lights');
  return [...new Set(result)];
}

const protectedLighting = /boss|arena|monster|enemy|player|hideout|character.?select|login|worldmap|cinematic|microtransaction|mtx|league|breach|abyss|ritual|delirium|affliction|expedition|sanctum|portal|waypoint|shrine|chest|strongbox|trap|hazard|lava|toxic|poison|quest|altar|checkpoint|entrance|exit|beacon|signal|warning|telegraph|indicator|marker|ambient|fill_?light|firewall|explod|puzzle|mechanic|unique/;

function decorativeLightPath(path) {
  if (!/^metadata\/(?:terrain|effects\/environment|particles\/(?:enviro_effects|doodads))\//.test(path)) return false;
  if (protectedLighting.test(path)) return false;
  const file = path.split('/').pop();
  return /torch|brazier|candle|candelabra|chandelier|campfire|bonfire|fireplace|firepit|fire_pit|lantern|lamp|sconce|firebowl|standfire|firefx|firelight/.test(file) ||
    (/\/lights\//.test(path) && /(?:^|[_\d-])fire[_\d.-]/.test(file));
}

function reduceDecorativeLights(data, path, helpers) {
  return edit(data, text => {
    if (!/^\s*version\s+\d+\s+extends\s+"Metadata\/(?:FmtParent|Parent|Light)"\s/i.test(text)) return text;
    const block = helpers.clientBlock(text, 'Lights');
    if (!block.trim()) return text;

    const locations = [...text.matchAll(/(?:^|\n)[ \t]*Lights[ \t]*\r?\n[ \t]*\{/g)];
    if (locations.length !== 1) return text;
    const start = locations[0].index + locations[0][0].length;
    if (text.slice(start, start + block.length) !== block || text[start + block.length] !== '}') return text;

    const lights = [...block.matchAll(/^[ \t]*light[ \t]*=[ \t]*"([^"]+)"/gm)];
    if (!lights.length || lights.some(m => !['point_light', 'spot_light'].includes(m[1]))) return text;
    const states = [...block.matchAll(/^[ \t]*state[ \t]*=[ \t]*"([^"]*)"/gm)].map(m => m[1].toLowerCase());
    if (states.some(s => protectedLighting.test(s))) return text;

    const radiusPattern = /^([ \t]*radius[ \t]*=[ \t]*)(\d+(?:\.\d+)?|\.\d+)([ \t]*\r?)$/gm;
    const radii = [...block.matchAll(radiusPattern)].map(m => Number(m[2]));
    const radiusLines = [...block.matchAll(/^[ \t]*radius[ \t]*=/gm)];
    if (!radii.length || radii.length !== radiusLines.length) return text;
    // Preserve large lights that illuminate a substantial part of the scene.
    if (radii.some(r => r > 800)) return text;

    const colours = [...block.matchAll(/^[ \t]*colour[ \t]*=[ \t]*"([^"]+)"/gm)]
      .map(m => m[1].trim().split(/\s+/).map(Number));
    const file = path.split('/').pop();
    const smallCandle = /candle|candelabra/.test(file) &&
      lights.length === 1 && lights[0][1] === 'point_light' &&
      states.length === 1 && states[0] === '' &&
      !/animations|custom_style/.test(block) &&
      radii.every(r => r > 0 && r <= 350) &&
      colours.length === 1 && colours[0].length === 3 &&
      colours[0].every(c => Number.isFinite(c) && c >= 0 && c <= 0.75);

    let changed;
    if (smallCandle) {
      const nl = block.includes('\r\n') ? '\r\n' : '\n';
      // Prevent the mesh from creating a replacement light.
      changed = `${nl}\t\tdisable_mesh_lights = true${nl}\t`;
    } else {
      changed = block.replace(radiusPattern, (all, prefix, value, suffix) => {
        const radius = Number(value);
        if (radius <= 150) return all;
        return prefix + String(round(Math.max(150, radius * 0.75))) + suffix;
      });
    }
    return text.slice(0, start) + changed + text.slice(start + block.length);
  });
}

function vegetationPath(path) {
  if (!path.startsWith('metadata/terrain/doodads/') || !path.endsWith('.ao')) return false;
  if (excluded.test(path) || cue.test(path) || league.test(path) ||
      /hideout|mtx|microtransaction|worldmap|monster|enemy|shrine|quest|chest|portal|trap|hazard|toxic|poison|alien|snake|nograss|nofade|noflower|flowerpot|tree|rock|wall|pipe|facade|combined/.test(path)) return false;
  const file = path.split('/').pop();
  return /grass|flowers?|leaves|pebbles/.test(file);
}

const round = n => Number(n.toFixed(4));

function scaleCurve(line, key, factor) {
  const m = line.match(new RegExp(`^([ \\t]*${key}[ \\t]+)([^\\r\\n]*)(\\r?)$`));
  if (!m) return line;
  const tokens = m[2].trim().split(/\s+/);
  let start;
  if (tokens.length >= 2 && tokens[0] === '1' && /^\d+$/.test(tokens[1]) &&
      tokens.length === 2 + Number(tokens[1]) * 3) start = 2;
  else if (tokens.length >= 1 && /^\d+$/.test(tokens[0]) &&
      tokens.length === 1 + Number(tokens[0]) * 3) start = 1;
  else return line;
  for (let i = start + 1; i < tokens.length; i += 3) {
    const v = Number(tokens[i]);
    if (!Number.isFinite(v)) return line;
    if (v > 0) tokens[i] = String(round(v * factor));
  }
  return m[1] + tokens.join(' ') + m[3];
}

function density(e, factor, reduceSingle = false) {
  let raw = e.raw;
  if (e.kind === 'cpu') {
    raw = raw.split('\n').map(line => {
      const a = scaleCurve(line, 'particles_per_second', factor);
      return scaleCurve(a, 'particles_per_second_V2', factor);
    }).join('\n');
  } else {
    const g = JSON.parse(raw);
    let changed = false;
    if (g.use_pps === true && Array.isArray(g.particles_per_second?.points)) {
      for (const p of g.particles_per_second.points) {
        if (typeof p.value === 'number' && p.value > 0) { p.value = round(p.value * factor); changed = true; }
      }
      if (typeof g.particles_per_second.variance === 'number') {
        g.particles_per_second.variance = round(g.particles_per_second.variance * factor);
      }
    } else if (!g.particles_count_expr) {
      for (const key of ['particles_count', 'particles_count_min', 'particles_count_max']) {
        if (typeof g[key] === 'number' && g[key] > 1) {
          g[key] = Math.max(1, Math.round(g[key] * factor));
          changed = true;
        }
      }
    }
    if (!changed && reduceSingle) {
      const chance = typeof g.emit_chance === 'number' ? g.emit_chance : 100;
      if (chance > 0) {
        g.emit_chance = round(chance * factor);
        changed = true;
      }
    }
    if (changed) raw = JSON.stringify(g, null, 4);
  }
  return raw;
}

function particleEdit(data, path, choose, reduce = null, factor = 0.4, reduceSingle = false) {
  if (data.equals(emptyPet)) return data;
  const pet = parsePet(data);
  const es = pet.emitters;
  if (!es.length) return data;
  const keep = new Set(es.map((_, i) => i));
  if (choose) {
    for (const i of choose(es)) keep.delete(i);
  }
  const visibleBefore = es.some(e => e.visible && !e.disabled);
  if (visibleBefore && ![...keep].some(i => es[i].visible && !es[i].disabled)) {
    return data;
  }

  let text = pet.text;
  let densityChanged = false;
  if (reduce) {
    for (let i = es.length - 1; i >= 0; i--) {
      const e = es[i];
      if (!keep.has(i) || !e.visible || e.disabled || cue.test(e.label.toLowerCase()) || !reduce(e, i)) continue;
      const raw = density(e, factor, reduceSingle);
      if (raw !== e.raw) {
        text = text.slice(0, e.start) + raw + text.slice(e.end);
        densityChanged = true;
      }
    }
  }
  let output = densityChanged
    ? Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from(text, 'utf16le')])
    : data;
  const removed = es.length - keep.size;
  if (removed) {
    const updated = densityChanged ? parsePet(output) : pet;
    output = serializePet(updated, keep);
  }
  if (output !== data) {
    const verified = parsePet(output);
    if (verified.version !== pet.version || verified.emitters.length !== keep.size) {
      throw new Error(`Particle round-trip verification failed for ${path}`);
    }
  }
  return { data: output, removed };
}

const isVisible = e => e.visible && !e.disabled;
const label = e => e.label.toLowerCase();
const protectedEmitter = e => cue.test(label(e)) || e.conditional || e.weapon;

function simplify(es, preservePersistent = true) {
  const visible = es.map((e, i) => i).filter(i => isVisible(es[i]));
  if (visible.length < 2) return [];
  const best = list => list.reduce((a, b) => a < 0 || emitterScore(es[b]) > emitterScore(es[a]) ? b : a, -1);
  const bodies = visible.filter(i => !area.test(label(es[i])));
  const core = best(bodies.length ? bodies : visible);
  const keep = new Set([core]);
  const boundary = best(visible.filter(i => area.test(label(es[i])) && !/distort|shimmer|blur/.test(label(es[i]))));
  if (boundary >= 0) keep.add(boundary);
  for (const i of visible) {
    if (protectedEmitter(es[i]) || (preservePersistent && es[i].persistent)) keep.add(i);
  }
  if (!es[core].continuous) {
    const continuous = visible.filter(i => es[i].continuous || es[i].persistent);
    if (continuous.length && !continuous.some(i => keep.has(i))) keep.add(best(continuous));
  }
  const delayed = visible.filter(i => es[i].delay > 0.15 && !decorative.test(label(es[i])));
  if (delayed.length && !delayed.some(i => keep.has(i)) && es[core].delay <= 0.15) keep.add(best(delayed));
  return visible.filter(i => !keep.has(i));
}

function removeDecorative(es, predicate) {
  const visible = es.map((e, i) => i).filter(i => isVisible(es[i]));
  const remove = visible.filter(i => {
    const e = es[i];
    const l = label(e);
    return !protectedEmitter(e) && !area.test(l) && predicate(e, l);
  });
  // Always leave at least one visible layer to communicate the effect.
  if (remove.length >= visible.length && remove.length) {
    const retained = remove.reduce((a, b) => emitterScore(es[b]) > emitterScore(es[a]) ? b : a);
    return remove.filter(i => i !== retained);
  }
  return remove;
}

function shortenTrails(data, factor = 0.5) {
  if (data.equals(emptyPet)) return data;
  return edit(data, text => {
    if (/^\s*0(?:\s*\r?\n\s*version\s+\d+)?\s*$/.test(text)) return text;
    if (!/^\s*\d+\s*\r?\n/.test(text) || !/^\s*material\s+/m.test(text)) {
      throw new Error('Unsupported trail structure');
    }
    return text.replace(/\{[^{}]*\}/g, block => {
      const material = block.match(/^\s*material\s+"([^"]*)"/m)?.[1]?.toLowerCase() ?? '';
      if (!material || cue.test(material) || /ring|aoe|boundary|radius/.test(material.split('/').pop())) return block;
      return block.replace(/^([ \t]*(?:segment_duration|segment_duration_variance|trail_length|trail_length_variance)[ \t]+)(\d+(?:\.\d+)?|\.\d+)([ \t]*\r?)$/gm,
        (all, prefix, value, suffix) => Number(value) > 0 ? prefix + String(round(Number(value) * factor)) + suffix : all);
    });
  });
}

function reduceModels(data, path, editObject, clientBlock) {
  const text = decode(data).text;
  const file = path.split('/').pop();
  const meshes = ['SkinMesh', 'FixedMesh'].map(name => ({ name, text: clientBlock(text, name) }));
  const whole = meshes.filter(m => /^\s*(?:skin|fixed_mesh)\s*=/m.test(m.text));
  if (whole.length && !/ground_effects|blind|toxic|audio|sound/.test(path)) {
    const decorativeWhole = whole.every(m => {
      const model = m.text.match(/^\s*(?:skin|fixed_mesh)\s*=\s*"([^"]+)"/m)?.[1]?.split('/').pop().toLowerCase() ?? '';
      return /debris|dust|distort|shimmer|mblur/.test(model) ||
        /(?:^|_)(?:dust|debris|distort|distortion|shimmer)[_\d]*\.ao$/.test(file);
    });
    if (decorativeWhole && !whole.some(m => cue.test(m.text.toLowerCase()) || /ring|aoe|circle/.test(m.text.toLowerCase()))) {
      return edit(data, t => editObject(t, whole.map(m => m.name)));
    }
  }

  // Hide only named decorative segments, retaining the rest of the model.
  return edit(data, t => t.replace(/((?:^|\n)[ \t]*SkinMesh[ \t]*\r?\n[ \t]*\{)([^}]*)(\})/g, (all, start, body, end) => {
    const shapes = [...body.matchAll(/^[ \t]*([A-Za-z0-9_]*Shape\d*)[ \t]*=[ \t]*"([^"]+)"/gm)];
    if (shapes.length < 2) return all;
    const hiddenMatch = body.match(/hide_segments[ \t]*=[ \t]*"([^"]*)"/);
    const hidden = hiddenMatch ? hiddenMatch[1].split(',').map(s => s.trim()).filter(Boolean) : [];
    const remove = shapes.filter(([, name, material]) => {
      if (/empty\.mat/i.test(material) || hidden.includes(name)) return false;
      const s = (name + ' ' + material.split('/').pop()).toLowerCase();
      return /smoke|dust|debris|distort|shimmer|mblur/.test(s) &&
        !cue.test(s) && !/ring|aoe|circle|core|main|projectile/.test(s);
    }).map(m => m[1]);
    if (!remove.length) return all;
    const remaining = shapes.filter(m => !hidden.includes(m[1]) && !remove.includes(m[1]) && !/empty\.mat/i.test(m[2]));
    if (!remaining.length) return all;
    const value = [...hidden, ...remove].join(',');
    let updated;
    if (hiddenMatch) updated = body.replace(hiddenMatch[0], `hide_segments = "${value}"`);
    else {
      const nl = body.includes('\r\n') ? '\r\n' : '\n';
      updated = body + `\t\thide_segments = "${value}"${nl}\t`;
    }
    return start + updated + end;
  }));
}

function shader(data) {
  return edit(data, text => {
    const changes = [
      [/float4\s+shimmer_amount\s*=\s*SAMPLE_TEX2D\(\s*shimmer_sampler\s*,[^;]+\)\s*;/, 'float4 shimmer_amount = float4(0.0f, 0.0f, 0.0f, 0.0f);'],
      [/if\s*\(\s*dof_enable\s*\)/, 'if( 0 )'],
      [/if\s*\(\s*length\(\s*blur_params\.xy\s*\)\s*>\s*1e-3f\s*\)/, 'if( 0 )'],
    ];
    let result = text;
    for (const [pattern, replacement] of changes) {
      const matches = result.match(new RegExp(pattern.source, 'g'));
      if (!matches || matches.length !== 1) throw new Error('Unsupported shader structure');
      result = result.replace(pattern, replacement);
    }
    return result;
  });
}

const moderateDecorative = /spark|ember|smoke|dust|debris|debri|mist|mote|leaves|pebbles?|ash(?:es)?[_.\d]/;
const importantShape = /core|body|head|main|projectile|proj|beam|slash|blade|wave|wall|ring|aoe|radius|outline|boundary|circle|decal|groundzone|toxic|poison|gas|cloud|marker|indicator|warning|telegraph/;

function rewriteEmitters(data, path, change) {
  if (data.equals(emptyPet)) return data;
  const pet = parsePet(data);
  let text = pet.text;
  for (let i = pet.emitters.length - 1; i >= 0; i--) {
    const e = pet.emitters[i];
    if (!isVisible(e)) continue;
    const raw = change(e);
    if (raw !== e.raw) text = text.slice(0, e.start) + raw + text.slice(e.end);
  }
  if (text === pet.text) return data;
  const output = Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from(text, 'utf16le')]);
  const verified = parsePet(output);
  if (verified.version !== pet.version || verified.emitters.length !== pet.emitters.length) {
    throw new Error(`Particle round-trip verification failed for ${path}`);
  }
  return output;
}

function cpuScale(raw, keys, factor, minimum = 0) {
  return raw.split('\n').map(line => {
    const m = line.match(/^([ \t]*)([A-Za-z0-9_]+)([ \t]+)([^\r\n]*)(\r?)$/);
    if (!m || !keys.includes(m[2])) return line;
    const tokens = m[4].trim().split(/\s+/);
    let indices = [];
    if (['particle_duration', 'particle_duration_variance'].includes(m[2]) && tokens.length === 1) {
      indices = [0];
    } else if (tokens.length >= 2 && tokens[0] === '1' && /^\d+$/.test(tokens[1]) &&
        tokens.length === 2 + Number(tokens[1]) * 3) {
      for (let i = 3; i < tokens.length; i += 3) indices.push(i);
    } else if (tokens.length >= 1 && /^\d+$/.test(tokens[0]) &&
        tokens.length === 1 + Number(tokens[0]) * 3) {
      for (let i = 2; i < tokens.length; i += 2 + 1) indices.push(i);
    } else if (m[2] === 'particles_per_second' && tokens.length === 7 &&
        tokens.every(t => /^\d+(?:\.\d+)?$/.test(t))) {
      indices = tokens.map((_, i) => i);
    } else return line;
    for (const i of indices) {
      if (!/^\d+(?:\.\d+)?$/.test(tokens[i])) return line;
    }
    for (const i of indices) {
      const value = Number(tokens[i]);
      if (value > minimum) tokens[i] = String(round(Math.max(minimum, value * factor)));
    }
    return m[1] + m[2] + m[3] + tokens.join(' ') + m[5];
  }).join('\n');
}

function shortenLifetime(e, factor) {
  if (e.kind === 'cpu') {
    return cpuScale(e.raw, ['particle_duration', 'particle_duration_variance'], factor);
  }
  const g = JSON.parse(e.raw);
  let changed = false;
  for (const key of ['particle_duration_min', 'particle_duration_max']) {
    if (typeof g[key] === 'number' && g[key] > 0) {
      g[key] = round(g[key] * factor);
      changed = true;
    }
  }
  return changed ? JSON.stringify(g, null, 4) : e.raw;
}

function moderateParticles(data, path, context) {
  if (data.equals(emptyPet)) return data;
  return rewriteEmitters(data, path, e => {
    const l = label(e);
    if (protectedEmitter(e) || e.persistent || e.screen ||
        ['Gameplay', 'Essential'].includes(e.priority) ||
        !moderateDecorative.test(l) || importantShape.test(l)) return e.raw;

    // Avoid stacking reductions on decorative particles already changed by other options.
    const applied = context.applied ?? [];
    if (applied.includes('hits') || applied.includes('trails') || applied.includes('character')) {
      if (applied.includes('hits') || applied.includes('character') ||
          (applied.includes('trails') && e.mesh && /debris|debri|dust|smoke|pebble/.test(l))) return e.raw;
    }
    if (applied.includes('blood') && /blood|gore/.test(l)) return e.raw;

    let raw = density(e, 0.65);
    if (e.kind === 'cpu' && raw === e.raw) {
      raw = cpuScale(e.raw, ['particles_per_second', 'particles_per_second_V2'], 0.65);
    }
    const updated = { ...e, raw };
    let lifetime = 0;
    if (e.kind === 'gpu') lifetime = Number(JSON.parse(raw).particle_duration_max ?? 0);
    else lifetime = Number(raw.match(/^[ \t]*particle_duration[ \t]+(\d+(?:\.\d+)?)/m)?.[1] ?? 0);
    // Shorten only lingering decorative particles.
    if (lifetime >= 0.8) raw = shortenLifetime(updated, 0.8);
    return raw;
  });
}

const groundMark = /scorch|scratch|burnmark|burn_mark|soot|blood_?splat|corpseexplosion/;

function reduceDecals(data, path, helpers) {
  if (path.endsWith('.ao')) {
    return edit(data, text => {
      const block = helpers.clientBlock(text, 'DecalEvents');
      if (!block.includes('DecalEventType')) return text;
      const types = [...block.matchAll(/"type"\s*:\s*"([^"]+)"/g)].map(m => m[1]);
      const atlases = [...block.matchAll(/"atlas"\s*:\s*"([^"]+)"/g)].map(m => m[1].toLowerCase());
      if (!types.length || types.some(t => t !== 'DecalEventType') || atlases.length !== types.length) return text;
      if (cue.test(block.toLowerCase()) || /warning|danger|telegraph|indicator|marker/.test(block.toLowerCase())) return text;
      if (!atlases.every(a => groundMark.test(a.split('/').pop()))) return text;
      return helpers.editObject(text, ['DecalEvents']);
    });
  }
  if (!groundMark.test(decode(data).text.toLowerCase())) return data;
  return rewriteEmitters(data, path, e => {
    const l = label(e);
    if (protectedEmitter(e) || e.persistent || e.continuous ||
        ['Gameplay', 'Essential'].includes(e.priority)) return e.raw;
    if (e.kind !== 'gpu') return e.raw;
    const g = JSON.parse(e.raw);
    if (g.render_passes.length !== 1) return e.raw;
    const material = g.render_passes[0].render_material.split('/').pop().toLowerCase();
    if (!groundMark.test(material) || /ring|aoe|circle|core|main|projectile|firewave/.test(material)) return e.raw;
    if (Number(g.particle_duration_max ?? 0) < 0.5) return e.raw;
    return shortenLifetime(e, 0.6);
  });
}

function disableWind(data, helpers) {
  return edit(data, text => {
    const block = helpers.clientBlock(text, 'WindEvents');
    const types = [...block.matchAll(/"type"\s*:\s*"([^"]+)"/g)].map(m => m[1]);
    if (!types.length || types.some(t => t !== 'WindEventType')) return text;
    return helpers.editObject(text, ['WindEvents']);
  });
}

function reduceVegetation(data, path, helpers) {
  // Keep about half of the decorative variants so the environment retains its vegetation.
  let hash = 0;
  for (const ch of path) hash = (Math.imul(hash, 31) + ch.charCodeAt(0)) >>> 0;
  if (hash % 2 !== 0) return data;
  return edit(data, text => {
    if (!/^\s*version\s+\d+\s+extends\s+"Metadata\/FmtParent"\s/i.test(text)) return text;
    // Only modify simple static objects without collision, attachments, or gameplay components.
    const components = [...text.matchAll(/^[ \t]*([A-Za-z][A-Za-z0-9_]*)[ \t]*\r?\n[ \t]*\{/gm)].map(m => m[1]);
    if (components.some(c => !['client', 'FixedMesh', 'Lights', 'Hull'].includes(c))) return text;
    for (const m of text.matchAll(/(?:^|\n)[ \t]*(Lights|Hull)[ \t]*\r?\n[ \t]*\{([^}]*)\}/g)) {
      if (m[2].trim()) return text;
    }
    const mesh = helpers.clientBlock(text, 'FixedMesh');
    const model = mesh.match(/^\s*fixed_mesh\s*=\s*"([^"]+)"/m)?.[1]?.toLowerCase();
    if (!model) return text;
    const file = model.split('/').pop();
    if (!/grass|flower|leaves|pebbles/.test(file) ||
        /tree|rock|wall|pipe|pot|nograss|noflower|combined|monster|alien|boss|shrine|chest|trap/.test(file)) return text;
    const remaining = text.replace(/extends\s+"Metadata\/FmtParent"/i, '');
    if (/metadata[/\\]/i.test(remaining) || /attached_object|walk_|collision/i.test(remaining)) return text;
    return helpers.editObject(text, ['FixedMesh']);
  });
}

export function transformAdditionalEffect(data, path, option, context, helpers) {
  if (context.shared?.has(path)) return data;
  if (option === 'distortion') return path === postShader ? shader(data) : data;

  if (path.endsWith('.trl')) return shortenTrails(data, option === 'cosmetics' ? 0.4 : 0.5);
  if (path.endsWith('.ao')) {
    if (option === 'decals') return reduceDecals(data, path, helpers);
    if (option === 'wind') return disableWind(data, helpers);
    if (option === 'vegetation') return reduceVegetation(data, path, helpers);
    if (option === 'lights') return reduceDecorativeLights(data, path, helpers);
    return option === 'trails' ? reduceModels(data, path, helpers.editObject, helpers.clientBlock) : data;
  }
  if (!path.endsWith('.pet') || data.equals(emptyPet)) return data;

  if (option === 'moderate') return moderateParticles(data, path, context);
  if (option === 'decals') return reduceDecals(data, path, helpers);
  if (option === 'cosmetics') {
    const skill = path.startsWith('metadata/effects/microtransactions/spells/');
    return particleEdit(data, path, es => simplify(es, skill),
      e => !skill || decorative.test(label(e)), 0.4);
  }
  if (option === 'trails') {
    // Remove only decorative mesh particles; retain projectiles and area boundaries.
    return particleEdit(data, path, es => removeDecorative(es, (e, l) =>
      Boolean(e.mesh) && /debris|debri|dust|smoke|distort|shimmer|mblur|pebble/.test(l) &&
      !/projectile|proj|core|main/.test(l)));
  }
  if (option === 'hits') {
    const blood = e => /blood|gore/.test(label(e));
    if (!/^metadata\/effects\/spells\/(?:hit_and_blood|weapon_hit_fx)\//.test(path)) {
      const impactDecoration = e => /flash|flare|spark|debris|debri|dust|smoke|pebble|mblur/.test(label(e)) &&
        !/core|main|projectile/.test(label(e)) && !['Gameplay', 'Essential'].includes(e.priority) &&
        !(context.selected?.has('blood') && blood(e));
      return particleEdit(data, path, es => removeDecorative(es, e => impactDecoration(e)),
        e => impactDecoration(e) && !area.test(label(e)), 0.5);
    }
    return particleEdit(data, path, es => {
      const visible = es.map((e, i) => i).filter(i => isVisible(es[i]));
      if (visible.length < 2) return [];
      const feedback = visible.filter(i => !/flash|flare|darkbg|blur|distort|smoke|dust|debris/.test(label(es[i])));
      const candidates = feedback.length ? feedback : visible;
      const core = candidates.reduce((a, b) => emitterScore(es[b]) > emitterScore(es[a]) ? b : a);
      return visible.filter(i => i !== core && !protectedEmitter(es[i]) && !area.test(label(es[i])) &&
        !(context.selected?.has('blood') && blood(es[i])));
    }, (e, i) => {
      if (context.selected?.has('blood') && blood(e)) return false;
      // Keep a small amount of hit feedback while reducing standalone splashes.
      return /blood_types|\/environment\//.test(path) || decorative.test(label(e)) ||
        /spark|debris|dust|mud|lava|splash/.test(label(e));
    }, 0.35, true);
  }
  if (option === 'league') {
    const weather = path.startsWith('metadata/effects/weather_attachments/') || context.leagueParticles?.has(path);
    const ambient = e => {
      const l = label(e);
      if (cue.test(l) || area.test(l) || /lightning|ball_lightning|fire|flame|lava|toxic|gas/.test(l)) return false;
      return decorative.test(l) || e.priority === 'Cosmetic' ||
        (weather && /sand|wind|spark|prtcls|particles|wisp/.test(l));
    };
    if (weather) {
      return particleEdit(data, path, null, ambient, 0.3);
    }
    return particleEdit(data, path,
      es => removeDecorative(es, (e, l) => ambient(e) && (e.priority === 'Cosmetic' || decorative.test(l))),
      ambient, 0.4);
  }
  if (option === 'character') {
    const footsteps = path.startsWith('metadata/effects/environment/footsteps_four/');
    if (footsteps) {
      const pet = parsePet(data);
      if (!pet.emitters.length || pet.emitters.some(e => cue.test(label(e)))) return data;
      return { data: emptyPet, removed: pet.emitters.length };
    }
    const water = /waterfall|water_splash|water_ripple|bubbleripple/.test(path);
    if (water) return particleEdit(data, path, null, () => true, 0.4);
    return particleEdit(data, path, es => simplify(es, true),
      e => !area.test(label(e)), 0.5);
  }
  return data;
}
