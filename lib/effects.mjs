// Reduce cosmetic particle emitters in the game's UTF-16LE .pet files.
// Parent animated objects, trails, models and gameplay data are left unchanged.

export const effectsVersion = 2;

export const effectCategories = {
  4: '屍爆／奉獻',
  5: '地面效果',
  6: '捷報／元素匯流',
  7: '近戰與長矛',
  8: '元素法術',
  9: '輔助技能',
};

const protectedPath = /(?:^|\/)(?:monsters?_effects|monsters?|microtransactions)(?:\/|$)|telegraph|warning|danger|indicator|marker|signal(?:ing)?|corpseselection|vaal_marker|\/ui[_/]/;
const indicatorPattern = /marker|indicator|telegraph|warning|danger|radius|outline|boundary|damagemarker/;
const areaPattern = /ring|aoe|radius|outline|boundary|decal|groundzone|rune_aura|circle/;
const distortionPattern = /distort|shimmer|shimer|blur|caustics|oomph|mblur/;
const debrisPattern = /spark|ember|smoke|dust|debris|debri|mist|spray|snow|ash|droplet|drops/;

// Ice ground already has one particle layer. These fire floor and flame wall files
// reuse that same visible body, but monsters also reference them, so they were
// previously left fully intact. Keep reducing only the extra fire particles.
export function simplifySharedFireFloor(path) {
  const value = String(path ?? '').toLowerCase();
  return value === 'metadata/effects/spells/grd_zones/fx/burninggrd_01.pet' ||
    value === 'metadata/effects/spells/grd_zones/fx/burst_fire_01.pet' ||
    value === 'metadata/effects/spells/grd_zones/fx/transitionwave_fire_01.pet' ||
    value === 'metadata/particles/ground_effects_v3/burning/start_burst_circle.pet' ||
    /^metadata\/effects\/spells\/flame_wall\/pet\/fire_(?:box_loop|box_start|point_start)\.pet$/.test(value);
}

export function isFloorEffect(path) {
  const value = String(path ?? '').toLowerCase();
  if (!value.endsWith('.pet') || protectedPath.test(value)) return false;
  return /^(?:metadata\/(?:effects\/spells\/(?:grd_zones|ground_effects(?:_v[23])?|flame_wall|holy_consecrate)|particles\/(?:ground_effects(?:_v[23])?|flame_wall)|particles\/fire_spear\/burning_ground)\/)/.test(value);
}

export function effectCategory(input) {
  const path = input.toLowerCase();
  if (!path.endsWith('.pet') || protectedPath.test(path)) return null;

  let root;
  let folder;
  let rest;
  let match = path.match(/^metadata\/effects\/spells\/([^/]+)\/(.+\.pet)$/);
  if (match) {
    root = 'spells';
    [, folder, rest] = match;
  } else {
    match = path.match(/^metadata\/particles\/([^/]+)\/(.+\.pet)$/);
    if (!match) return null;
    root = 'particles';
    [, folder, rest] = match;
  }

  if (root === 'spells') {
    if (/^supports$/.test(folder) && /^(chain|fork|scattershot|spell_echo|unleash)[^/]*\//.test(rest)) return 9;
    if (folder === 'supports' && /^freezefork\//.test(rest)) return 9;
    if (folder === 'spell_unleash') return 9;
    if (folder === 'lightning_arc' && /chainfork/.test(rest)) return 9;
    if (folder === 'wand_ember_bolt' && /\/fork_/.test('/' + rest)) return 9;
    if (folder === 'bow_trick_shot' && /proj_chain\.pet$/.test(rest)) return 9;
    if (folder === 'crossbow_permafrost' && /projectilechain/.test(rest)) return 9;

    if (/^(detonate_dead_v2|offering.*|necromancer_offerings|necromancer_detonatedead|witch_detonate_dead)$/.test(folder)) return 4;

    if (folder === 'grd_zones') {
      return /burn|chill|cold|shock|lightning|consecrat|holy|fire/.test(rest) ? 5 : null;
    }
    if (folder === 'holy_consecrate') return 5;
    if (/^ground_effects/.test(folder)) {
      return /^(fire|ice|lightning|holy|burning|chilled|shocking|consecrated)\//.test(rest) ? 5 : null;
    }

    if (/^(cold_herald_of_ice|herald.*|lightning_herald_of_thunder|fire_heraldofash|reservation_.*herald.*|reservation_herald.*|reservation_elementalconflux)$/.test(folder)) return 6;

    if (/^(duelist_|assassin_|shadow_|monk_|spear_|huntress_)/.test(folder)) {
      return /tornado/.test(folder) ? 8 : 7;
    }

    if (/^(flame_wall|tornado.*|druid_tornado|crossbow_.*grenade.*|lightning_.*|fire_.*|cold_.*|crystal_bloom|druid_crystalrain)$/.test(folder)) return 8;
    return null;
  }

  if (/^(detonate_dead_v2|offering.*|blood_offering)$/.test(folder)) return 4;
  if (folder === 'ground_effects' && /^(fire|ice|lightning|holy)\//.test(rest)) return 5;
  if (folder === 'ground_effects_v2' && /^consecrated\//.test(rest)) return 5;
  if (folder === 'ground_effects_v3' && /^(burning|shocking|chilled|consecrated)\//.test(rest)) return 5;
  if (/^herald/.test(folder)) return 6;
  if (folder === 'chaining_physical_projectile') return 9;
  if (folder === 'glacial_cascade') return /unleash/.test(rest) ? 9 : 8;
  return null;
}

function skipSpace(text, pos) {
  while (pos < text.length && /\s/.test(text[pos])) pos++;
  return pos;
}

function jsonEnd(text, pos) {
  const first = text[pos];
  if (first === '"') {
    for (let i = pos + 1; i < text.length; i++) {
      if (text[i] === '\\') i++;
      else if (text[i] === '"') return i + 1;
    }
    throw new Error('Unterminated JSON string');
  }
  if (first === '{' || first === '[') {
    let depth = 0;
    for (let i = pos; i < text.length; i++) {
      const ch = text[i];
      if (ch === '"') {
        i = jsonEnd(text, i) - 1;
      } else if (ch === '{' || ch === '[') {
        depth++;
      } else if (ch === '}' || ch === ']') {
        depth--;
        if (depth === 0) return i + 1;
      }
    }
    throw new Error('Unterminated JSON value');
  }
  let i = pos;
  while (i < text.length && !/[\s,\]}]/.test(text[i])) i++;
  if (i === pos) throw new Error('Invalid JSON value');
  return i;
}

const knownGpuKeys = new Set([
  'particle_duration_min', 'particle_duration_max', 'scale_emitter_duration', 'scale_particle_duration',
  'reverse_bones', 'is_continuous', 'lock_translation', 'lock_translation_to_bone', 'lock_to_screen',
  'lock_scale_x', 'lock_scale_y', 'lock_scale_z', 'lock_scale_x_to_bone', 'lock_scale_y_to_bone',
  'lock_scale_z_to_bone', 'lock_movement', 'lock_movement_to_bone', 'bounding_size', 'ignore_bounding',
  'apply_weapon_material', 'apply_weapon_mesh', 'lock_rotation', 'lock_rotation_to_bone', 'ui_name',
  'particle_mesh', 'update_material', 'culling_prio', 'min_animation_speed', 'emit_chance', 'emit_once',
  'render_passes', 'emitter_duration_min', 'emitter_duration_max', 'is_persistent', 'emitters_per_sec',
  'culling_tag', 'interval', 'group_size', 'vertex_groups', 'emit_when_orphaned', 'lock_along',
  'lock_along_to_bone', 'scale_simulation_speed', 'update_dyn_when_orphaned', 'emit_burst',
  'independent_group_culling', 'count_type', 'use_mainhand_weapon', 'particles_count', 'mesh_set',
  'short_distance_teleport', 'cull_oldest', 'enable_cpu_culling2', 'cpu_culling_fade_out_time',
  'cpu_culling_effect_world_radius', 'cpu_culling_num_sections', 'support_merged_groups',
  'culling2_offset_behaviour', 'cpu_culling_bone_offset', 'cpu_culling_fade_out_delay',
  'particles_count_min', 'particles_count_max', 'inherit_weapon_material', 'use_pps',
  'particles_per_second', 'particles_distribution', 'lock_rotation_bone_fixed', 'count_tye',
  'particles_count_expr', 'group_size_shift', 'face_lock', 'lock_condition', 'inverse_lock_condition',
  'apply_weapon_face_lock', 'emitter_duration_expr',
]);

function base(value) {
  return String(value ?? '').replaceAll('\\', '/').split('/').pop().toLowerCase();
}

export function parsePet(data) {
  if (data.length < 4 || data.length % 2 !== 0 || data[0] !== 0xff || data[1] !== 0xfe) {
    throw new Error('Unsupported particle encoding');
  }
  const text = data.subarray(2).toString('utf16le');
  if (!Buffer.from(text, 'utf16le').equals(data.subarray(2))) throw new Error('Invalid UTF-16 particle data');

  let header = text.match(/^version ([2-5])(\r?\n)(\d+)(\r?\n)/);
  let version;
  let count;
  let countStart;
  if (header) {
    version = Number(header[1]);
    count = Number(header[3]);
    countStart = header[0].indexOf(header[2]) + header[2].length;
  } else {
    header = text.match(/^(\d+)(\r?\n)/);
    if (!header) throw new Error('Unsupported particle header');
    version = 1;
    count = Number(header[1]);
    countStart = 0;
  }
  if (!Number.isSafeInteger(count) || count < 0 || count > 1000) throw new Error('Invalid emitter count');

  const emitters = [];
  let pos = header[0].length;
  for (let i = 0; i < count; i++) {
    const start = skipSpace(text, pos);
    if (text[start] !== '{') throw new Error('Expected CPU emitter');
    const closing = /\r?\n\}(?=\r?\n|\s*$)/g;
    closing.lastIndex = start;
    const endMatch = closing.exec(text);
    if (!endMatch) throw new Error('Unterminated CPU emitter');
    const end = endMatch.index + endMatch[0].length;
    const raw = text.slice(start, end);
    const lines = raw.split(/\r?\n/).map(line => line.trim()).filter(Boolean);
    if (lines[0] !== '{' || lines.at(-1) !== '}' || !/^[A-Za-z]+Emitter$/.test(lines[1] ?? '') ||
        !/^"[^"]*"$/.test(lines[2] ?? '') || (raw.match(/[{}]/g) ?? []).length !== 2) {
      throw new Error('Unsupported CPU emitter');
    }
    const fields = new Map();
    for (const line of lines.slice(3, -1)) {
      const space = line.indexOf(' ');
      if (space > 0) fields.set(line.slice(0, space), line.slice(space + 1));
    }
    const material = lines[2].slice(1, -1);
    const mesh = (fields.get('mesh_filename') ?? '""').replace(/^"|"$/g, '');
    const duration = Number(fields.get('particle_duration') ?? 0);
    const emitterDuration = Number(fields.get('emitter_duration') ?? 0);
    const interval = (fields.get('emit_interval') ?? '').split(/\s+/).map(Number);
    emitters.push({
      kind: 'cpu', start, end, raw,
      label: `${base(material)} ${base(mesh)}`,
      priority: fields.get('priority') ?? '',
      mesh: base(mesh),
      bone: fields.get('is_locked_to_bone') === '1' || fields.get('is_locked_movement_to_bone') === '1',
      weapon: false,
      screen: false,
      conditional: false,
      continuous: fields.get('is_infinite') === '1',
      persistent: false,
      delay: interval.length >= 5 && Number.isFinite(interval[4]) ? interval[4] : 0,
      duration: (Number.isFinite(duration) ? duration : 0) + (Number.isFinite(emitterDuration) ? emitterDuration : 0),
      visible: Boolean(material),
      disabled: false,
    });
    pos = end;
  }

  const cpuEnd = pos;
  let gpuStart = -1;
  let gpuEnd = -1;
  pos = skipSpace(text, pos);
  if (pos < text.length) {
    if (version < 3) throw new Error('Unexpected data after legacy emitters');
    const json = JSON.parse(text.slice(pos));
    if (!json || Array.isArray(json) || typeof json !== 'object' ||
        Object.keys(json).length !== 1 || !Array.isArray(json.gpu_emitters)) {
      throw new Error('Unsupported GPU particle structure');
    }
    let cursor = skipSpace(text, pos + 1);
    const keyEnd = jsonEnd(text, cursor);
    cursor = skipSpace(text, keyEnd);
    if (text[cursor] !== ':') throw new Error('Invalid GPU particle structure');
    gpuStart = skipSpace(text, cursor + 1);
    if (text[gpuStart] !== '[') throw new Error('Expected GPU emitter array');
    gpuEnd = jsonEnd(text, gpuStart);
    cursor = skipSpace(text, gpuStart + 1);
    let index = 0;
    while (text[cursor] !== ']') {
      const end = jsonEnd(text, cursor);
      const e = json.gpu_emitters[index++];
      if (!e || Array.isArray(e) || typeof e !== 'object' || !Array.isArray(e.render_passes) ||
          Object.keys(e).some(key => !knownGpuKeys.has(key))) {
        throw new Error('Unsupported GPU emitter');
      }
      const materials = e.render_passes.map(pass => {
        if (!pass || typeof pass !== 'object' || typeof pass.render_material !== 'string') {
          throw new Error('Unsupported particle render pass');
        }
        return pass.render_material;
      });
      const meshes = [e.particle_mesh, ...e.render_passes.map(pass => pass.particle_mesh)].filter(Boolean).map(base);
      const material = materials.filter(Boolean).map(base).join(' ') || base(e.update_material);
      const bone = Object.entries(e).some(([key, value]) =>
        key.startsWith('lock_') && key.includes('bone') &&
        (value === true || (typeof value === 'string' && value !== 'Disabled' && value !== '')));
      emitters.push({
        kind: 'gpu', start: cursor, end, raw: text.slice(cursor, end),
        label: `${material} ${meshes.join(' ')} ${String(e.ui_name ?? '').toLowerCase()}`,
        priority: e.culling_prio ?? '',
        mesh: meshes.join(' '),
        bone,
        weapon: Boolean(e.apply_weapon_material || e.apply_weapon_mesh || e.inherit_weapon_material),
        screen: e.lock_to_screen === true,
        conditional: e.lock_condition !== undefined ||
          /bit_and|==|\?/.test(String(e.particles_count_expr ?? '')),
        continuous: e.is_continuous === true,
        persistent: e.is_persistent === true,
        delay: Number(e.interval?.min_start ?? 0),
        duration: Number(e.particle_duration_max ?? 0) + Number(e.emitter_duration_max ?? 0),
        visible: materials.some(Boolean),
        disabled: e.emit_chance === 0,
      });
      cursor = skipSpace(text, end);
      if (text[cursor] === ',') cursor = skipSpace(text, cursor + 1);
      else if (text[cursor] !== ']') throw new Error('Invalid GPU emitter separator');
    }
    if (index !== json.gpu_emitters.length) throw new Error('GPU emitter count mismatch');
  } else if (version >= 4) {
    throw new Error('Missing GPU particle section');
  }
  return { text, version, countStart, count, cpuEnd, gpuStart, gpuEnd, emitters };
}

export function serializePet(pet, keep) {
  const cpu = pet.emitters.filter((e, i) => e.kind === 'cpu' && keep.has(i));
  const gpu = pet.emitters.filter((e, i) => e.kind === 'gpu' && keep.has(i));
  const text = pet.text;
  const newline = text.includes('\r\n') ? '\r\n' : '\n';
  const countEnd = pet.countStart + String(pet.count).length;
  let output = text.slice(0, pet.countStart) + String(cpu.length) + text.slice(countEnd);

  // Build from the original text after updating only the count; offsets remain relative to the tail.
  const delta = String(cpu.length).length - String(pet.count).length;
  const adjusted = output;
  const slice = (start, end) => adjusted.slice(start + delta, end + delta);

  const firstCpu = pet.emitters.find(e => e.kind === 'cpu');
  if (firstCpu) {
    let prefix = slice(countEnd, firstCpu.start);
    const cpuText = cpu.map(e => e.raw).join(newline);
    output = adjusted.slice(0, countEnd + delta) + prefix + cpuText;
    const lastCpu = pet.emitters.filter(e => e.kind === 'cpu').at(-1);
    const suffix = slice(lastCpu.end, pet.gpuStart >= 0 ? pet.gpuStart : text.length);
    output += cpu.length === 0 ? newline + suffix.replace(/^\s+/, '') : suffix;
  } else {
    output = slice(0, pet.gpuStart >= 0 ? pet.gpuStart : text.length);
  }

  if (pet.gpuStart >= 0) {
    if (gpu.length === 0) {
      output += '[]';
    } else {
      output += `[${newline}${gpu.map(e => '        ' + e.raw).join(',' + newline)}${newline}    ]`;
    }
    output += slice(pet.gpuEnd, text.length);
  }
  return Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from(output, 'utf16le')]);
}

function isArea(e) {
  if (indicatorPattern.test(e.label)) return true;
  if (distortionPattern.test(e.label.split(' ')[0])) return false;
  return areaPattern.test(e.label);
}

function score(e, category) {
  let value = 0;
  if (!e.visible || e.disabled) value -= 1000;
  if (e.priority === 'Gameplay') value += 30;
  else if (e.priority === 'Essential') value += 28;
  else if (e.priority === 'Important') value += 15;
  else if (e.priority === 'Cosmetic') value -= 10;
  else if (e.priority === 'Debug') value -= 100;

  if (/core|body|head|main|projectile|proj/.test(e.label)) value += 22;
  if (/projectile|proj.*(?:core|head|sphere)|(?:projectile|proj)_(?:r|render)/.test(e.label) && !/ribbon|trail/.test(e.label)) value += 12;
  if (/flame|fire|tornado|swirl|wind|arc|bolt|beam|lightning|crystal|ice.*spike|wall/.test(e.label)) value += 8;
  if (debrisPattern.test(e.label)) value -= 24;
  if (/toxic.*(?:smoke|gas|cloud)|gas_cloud/.test(e.label)) value += 30;
  if (distortionPattern.test(e.label)) value -= 35;
  if (/flash|flare|lens/.test(e.label)) value -= 20;
  if (e.screen) value -= 40;
  if (e.continuous) value += 12;
  if (e.persistent) value += 12;
  if (e.delay > 0.15) value -= 12;
  value += Math.min(Math.max(e.duration, 0), 3) * 2;

  if (category === 5 && /flame|fire|snow|frost|ice|lightning|shock|holy|cross|ground|grd|wave/.test(e.label)) value += 12;
  if (category === 6) {
    if (/aoe.*ring|ring|shockwave|wave|expand/.test(e.label)) value += 35;
    if (/shard|ice.*spike/.test(e.label)) value -= 50;
  }
  if (category === 7 && /slash|trail|blade|ribbon|spear|thrust|wave|swing/.test(e.label)) value += 25;
  if (category === 8 && /crystal|spike/.test(e.label)) value += 12;
  return value;
}

function best(emitters, candidates, category) {
  let selected = -1;
  for (const i of candidates) {
    if (selected < 0 || score(emitters[i], category) > score(emitters[selected], category)) selected = i;
  }
  return selected;
}

export function emitterScore(emitter) {
  let value = score(emitter, 8);
  if (/slash|blade|spear|thrust|swing|swipe/.test(emitter.label)) value += 12;
  if (indicatorPattern.test(emitter.label)) value += 40;
  return value;
}

export function reducePet(data, path) {
  const category = effectCategory(path);
  if (!category) return { data, category: null, removed: 0 };
  // Some official particle files contain only the placeholder "0".
  if (data.equals(Buffer.from([0xff, 0xfe, 0x30, 0x00]))) return { data, category, removed: 0 };
  const pet = parsePet(data);
  const emitters = pet.emitters;
  if (emitters.length < 2) return { data, category, removed: 0 };

  const all = emitters.map((_, i) => i);
  const keep = new Set();
  const lower = path.toLowerCase();

  // Preserve explicit gameplay indicators and conditional layers.
  for (const i of all) {
    const e = emitters[i];
    if (indicatorPattern.test(e.label) || e.conditional || e.persistent) keep.add(i);
  }

  const areas = all.filter(i => isArea(emitters[i]) && emitters[i].visible && !emitters[i].disabled);
  const area = best(emitters, areas, category);

  if (category === 7) {
    // Keep weapon and bone attachments, plus the main attack trajectory.
    for (const i of all) {
      const e = emitters[i];
      if (e.weapon || e.bone) keep.add(i);
    }
    const core = best(emitters, all, category);
    keep.add(core);
    if (area >= 0) keep.add(area);
    for (const i of all) {
      const e = emitters[i];
      if (keep.has(i)) continue;
      const removable = /slash|trail|ribbon|swing|swipe|spark|ember/.test(e.label);
      if (!removable) keep.add(i);
    }
  } else if (category === 4) {
    const core = best(emitters, all, category);
    keep.add(core);
    if (area >= 0) keep.add(area);
    for (const i of all) {
      const e = emitters[i];
      if (keep.has(i)) continue;
      const removable = /blood|mist|bone|gib|shrapnel|debris|flash|flare|distort|shimmer|blur|oomph|smoke|ember|spark/.test(e.label) ||
        e.priority === 'Cosmetic';
      if (!removable) keep.add(i);
    }
  } else if (category === 6) {
    const explosion = /explo|impact|burst|onkill|on_kill|aoe|shatter|wave/.test(lower);
    if (explosion) {
      const candidates = all.filter(i => {
        const e = emitters[i];
        return e.visible && !e.disabled && !e.screen && !/shard|ice.*spike/.test(e.label);
      });
      const core = best(emitters, candidates.length ? candidates : all, category);
      keep.add(core);
      // Keep one area boundary if the selected expansion layer is a different emitter.
      if (area >= 0 && !/shard|ice.*spike/.test(emitters[area].label)) keep.add(area);
    } else {
      // Herald weapon buffs and conflux preparation communicate active status.
      const core = best(emitters, all, category);
      keep.add(core);
      for (const i of all) {
        const e = emitters[i];
        if (e.weapon || e.bone) keep.add(i);
        if (!(/flash|flare|spark|ember|smoke|blur|distort|shimmer|oomph|screen/.test(e.label) || e.screen)) {
          keep.add(i);
        }
      }
    }
  } else {
    // Ground zones, elemental spells and supports: retain one body and one area boundary.
    let candidates = all;
    if (category === 8 && area >= 0) {
      const bodies = all.filter(i => !isArea(emitters[i]) && emitters[i].visible && !emitters[i].disabled);
      if (bodies.length) candidates = bodies;
    }
    const core = best(emitters, candidates, category);
    keep.add(core);
    if (area >= 0) keep.add(area);

    // Preserve a continuous layer when the chosen core only plays once.
    if (!emitters[core].continuous) {
      const continuous = all.filter(i => emitters[i].continuous && emitters[i].visible && !emitters[i].disabled);
      if (continuous.length && !continuous.some(i => keep.has(i))) {
        keep.add(best(emitters, continuous, category));
      }
    }
    if (category === 8 || category === 9) {
      for (const i of all) {
        if (emitters[i].weapon) keep.add(i);
      }
    }
  }

  // Never turn a visible particle file into an empty or invisible one.
  if (![...keep].some(i => emitters[i].visible && !emitters[i].disabled)) {
    return { data, category, removed: 0 };
  }
  const removed = emitters.length - keep.size;
  if (removed === 0) return { data, category, removed: 0 };

  const output = serializePet(pet, keep);
  const verified = parsePet(output);
  const expected = emitters.filter((_, i) => keep.has(i)).map(e => e.raw);
  if (verified.version !== pet.version || verified.emitters.length !== expected.length ||
      verified.emitters.some((e, i) => e.raw !== expected[i])) {
    throw new Error(`Particle round-trip verification failed for ${path}`);
  }
  return { data: output, category, removed };
}
