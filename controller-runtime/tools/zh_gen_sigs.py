#!/usr/bin/env python3
"""Generate src/poe2zh_sigs.h from a PoE 2 macOS client executable (build-specific seeds).

Seeds are virtual addresses taken from offline resolution on supported builds (335119 Steam / 335043 standalone).
Masking logic is original to this launcher; patterns are read from the user's installed binary only.
"""
import re
import subprocess
import sys

# PoE 2 335119 (Steam) — refresh seeds when the game updates and re-run on the new executable.
TARGETS = [
    ("SUPPORT", 0x1020871B4, 24, "mode support gate"),
    ("PARSER", 0x102086FDC, 111, "user_input_mode parser"),
    ("ALLOC", 0x1033303A4, 32, "game allocator"),
    ("PADS_ATTACH", 0x1036F7490, 18, "pad attach listeners"),
    ("INPUT_MODE_SET", 0x1027D9E04, 31, "set input mode"),
    ("PLAYER_TICK", 0x10081944C, 16, "player input tick"),
    ("HAPTIC_PLAY", 0x10081511C, 65, "play haptic"),
    ("HAPTIC_STOP", 0x10081526C, 45, "stop haptic"),
    ("HEARTBEAT", 0x1008275A8, 45, "heartbeat haptic"),
    ("PAD_USER", 0x10081EDF8, 24, "pad user lookup"),
    ("LIST_APPEND", 0x10399A488, 32, "dropdown append"),
    ("MODE_LIST", 0x10127C5A4, 60, "input method list"),
    ("AREA_UI_CTOR", 0x101939888, 40, "area panel ctor"),
    ("SELECTION_CLEAR", 0x1019513C8, 14, "selection clear"),
    ("OODLE_DECOMPRESS", 0x100068E50, 24, "oodle decompress"),
    ("OODLE_MEMSIZE", 0x100067D14, 12, "oodle memsize"),
]
EXTRA_MASKS = {}
OPTIONAL_FROM = "PLAYER_TICK"
SITES = {
    "PARSER_BP": ("PARSER", 0x104, 0x39407FE9, "after gamepad compare"),
    "PARSER_RET": ("PARSER", 0x184, 0x39C07FE8, "parser return"),
    "PADMGR_ON": ("PADS_ATTACH", 0x24, 0x91002100, "connected list"),
    "PADMGR_OFF": ("PADS_ATTACH", 0x34, 0x91022100, "disconnected list"),
    "LSN_SIZE": ("INPUT_MODE_SET", 0x58, 0xF9400908, "listener size"),
    "LSN_CALL": ("INPUT_MODE_SET", 0x74, 0xF9401108, "listener call"),
    "MODE_ADRP": ("INPUT_MODE_SET", 0x14, None, "mode byte adrp"),
    "TICK_OBJ": ("PLAYER_TICK", 0x3C, 0xBD46BC01, "tick object"),
    "HP_OBJ": ("HAPTIC_PLAY", 0x94, 0xF9431A80, "haptics obj"),
    "HP_DEVS": ("HAPTIC_PLAY", 0x9C, 0x9100C014, "devices"),
    "HP_SCALE": ("HAPTIC_PLAY", 0xE4, 0xBD400801, "scale"),
    "HP_CALL": ("HAPTIC_PLAY", 0xF4, 0xF9401108, "play call"),
    "HS_CALL": ("HAPTIC_STOP", 0xAC, 0xF9401908, "stop call"),
    "HB_ROWS": ("HEARTBEAT", 0x50, 0x8B215014, "rows"),
    "HB_CAT": ("HEARTBEAT", 0x58, 0xB8419102, "category"),
    "PAD_GET": ("PAD_USER", 0x48, None, "singleton get"),
    "TRIG_CALL": ("PAD_USER", 0x9C, None, "trigger bl"),
    "PLAYER_PAD_LOOKUP": ("PAD_USER", 0x50, None, "lookup"),
    "DD_END": ("LIST_APPEND", 0x34, 0xF942D419, "dd end"),
    "DD_BEGIN": ("LIST_APPEND", 0x38, 0xF942D01A, "dd begin"),
    "ML_LABELS": ("MODE_LIST", 0x00, None, "labels"),
    "ML_IMG_VT": ("MODE_LIST", 0x10, None, "img vt"),
    "ML_ICONS": ("MODE_LIST", 0x1C, None, "icons"),
    "ML_MODE": ("MODE_LIST", 0x34, 0x394002BC, "mode byte"),
    "ML_LABEL_FN": ("MODE_LIST", 0x50, None, "label fn"),
    "ML_ADD": ("MODE_LIST", 0x60, 0xF942B908, "add item"),
    "ML_LOAD": ("MODE_LIST", 0xC8, None, "load img"),
    "ML_SET_ICON": ("MODE_LIST", 0xD8, None, "set icon"),
    "ML_RELEASE": ("MODE_LIST", 0xE8, None, "release"),
    "PC_NONE_MOV": ("AREA_UI_CTOR", 0x244, 0x52800FA9, "none mov"),
    "PC_NONE_STR": ("AREA_UI_CTOR", 0x248, 0xB9063269, "none str"),
    "PR_NONE_STR": ("SELECTION_CLEAR", 0x0C, 0xB9063109, "pr none"),
    "PR_SEL_ADD": ("SELECTION_CLEAR", 0x10, 0x9118A109, "pr sel"),
}
DROPDOWN_SLOT_ADD, DROPDOWN_SLOT_SELECT = 174, 196
PADMGR_VTABLE = 0x104D650F0
PADMGR_FIRST, PADMGR_N = 3, 11


def macho(path):
    out = subprocess.run(["otool", "-l", path], capture_output=True, text=True, check=True).stdout
    m = re.search(r"sectname __text\s+segname __TEXT\s+addr (\S+)\s+size (\S+)\s+offset (\d+)", out)
    segs = {}
    for s in re.finditer(r"segname (\S+)\s+vmaddr (\S+)\s+vmsize (\S+)\s+fileoff (\d+)\s+filesize (\d+)", out):
        segs[s[1]] = (int(s[2], 16), int(s[3], 16), int(s[4]), int(s[5]))
    return int(m[1], 16), int(m[2], 16), int(m[3]), segs


def mask_for(words):
    masks = []
    adrp_regs = {}
    n = len(words)
    for i, w in enumerate(words):
        mk = 0xFFFFFFFF
        if (w & 0x7C000000) == 0x14000000:
            imm = w & 0x3FFFFFF
            if imm & 0x2000000:
                imm -= 0x4000000
            if not (0 <= i + imm < n) or (w >> 31):
                mk = 0xFC000000
        elif (w & 0x9F000000) == 0x90000000:
            mk = 0x9F00001F
            adrp_regs[w & 31] = i
        elif (w & 0xFFC00000) == 0x91000000 and ((w >> 5) & 31) in adrp_regs:
            mk = 0xFFC003FF
        elif (w & 0x3B000000) == 0x39000000 and ((w >> 5) & 31) in adrp_regs:
            mk = 0xFFC003FF
        masks.append(mk)
    return masks


def main():
    path = sys.argv[1]
    data = open(path, "rb").read()
    taddr, tsize, toff, segs = macho(path)
    text = data[toff:toff + tsize]

    def words_at(addr, n):
        o = toff + (addr - taddr)
        return [int.from_bytes(data[o + 4 * k:o + 4 * k + 4], "little") for k in range(n)]

    def count_matches(ws, ms):
        best = None
        for k, (w, m) in enumerate(zip(ws, ms)):
            if m != 0xFFFFFFFF:
                continue
            c = text.count(w.to_bytes(4, "little"))
            if best is None or c < best[0]:
                best = (c, k)
        k = best[1]
        pat = ws[k].to_bytes(4, "little")
        hits, pos = [], text.find(pat)
        while pos != -1:
            if pos % 4 == 0 and pos >= 4 * k:
                st = pos - 4 * k
                if st + 4 * len(ws) <= len(text):
                    ok = all((int.from_bytes(text[st + 4 * j:st + 4 * j + 4], "little") & ms[j]) == (ws[j] & ms[j])
                             for j in range(len(ws)))
                    if ok:
                        hits.append(taddr + st)
            pos = text.find(pat, pos + 1)
        return hits, k

    out = [
        "// Generated by tools/zh_gen_sigs.py from the installed game executable.",
        "#pragma once",
        "#include <stdint.h>",
        "",
        "typedef struct { const char *name; uint64_t ref; uint32_t n, anchor; const uint32_t *w, *m; } zh_codesig_t;",
        "",
    ]
    names = []
    for name, addr, n, note in TARGETS:
        ws = words_at(addr, n)
        ms = mask_for(ws)
        for k, mk in EXTRA_MASKS.get(name, {}).items():
            ms[k] &= mk
        hits, anchor = count_matches(ws, ms)
        if hits != [addr]:
            sys.exit(f"{name}: matches {[hex(h) for h in hits]}, expected {addr:#x}")
        out.append(f"// {name}: {note}")
        out.append(f"static const uint32_t ZHSIGW_{name}[{n}] = {{{','.join(f'0x{w:08X}' for w in ws)}}};")
        out.append(f"static const uint32_t ZHSIGM_{name}[{n}] = {{{','.join(f'0x{m:08X}' for m in ms)}}};")
        names.append((name, addr, n, anchor))
        print(f"{name}: ok at {addr:#x}", file=sys.stderr)
    out.append("")
    out.append("enum { " + ", ".join(f"ZH_SIG_{n[0]}" for n in names) + ", ZH_SIG_COUNT };")
    out.append(f"#define ZH_SIG_FIRST_OPTIONAL ZH_SIG_{OPTIONAL_FROM}")
    out.append(f"#define ZH_DROPDOWN_SLOT_ADD {DROPDOWN_SLOT_ADD}")
    out.append(f"#define ZH_DROPDOWN_SLOT_SELECT {DROPDOWN_SLOT_SELECT}")
    out.append("static const zh_codesig_t ZH_SIGS[ZH_SIG_COUNT] = {")
    for name, addr, n, anchor in names:
        out.append(f'    {{"{name}", 0x{addr:X}ULL, {n}, {anchor}, ZHSIGW_{name}, ZHSIGM_{name}}},')
    out.append("};")
    out.append("")
    for site, (sym, off, word, note) in SITES.items():
        addr = dict((t[0], t[1]) for t in TARGETS)[sym]
        actual = words_at(addr + off, 1)[0]
        if word is not None and actual != word:
            sys.exit(f"{site}: expected {word:#x} at {sym}+{off:#x}, got {actual:#x}")
        out.append(f"// {site}: {note}")
        out.append(f"#define ZH_SITE_{site}_SIG ZH_SIG_{sym}")
        out.append(f"#define ZH_SITE_{site}_OFF 0x{off:X}")
        if word is not None:
            out.append(f"#define ZH_SITE_{site}_WORD 0x{word:08X}u")
    out.append("")
    dc = segs["__DATA_CONST"]
    stubs = []
    for k in range(PADMGR_N):
        o = dc[2] + (PADMGR_VTABLE + 8 * (PADMGR_FIRST + k) - dc[0])
        raw = int.from_bytes(data[o:o + 8], "little")
        tgt = 0x100000000 + (raw & 0xFFFFFFFFF)
        code = []
        for w in words_at(tgt, 4):
            code.append(w)
            if w == 0xD65F03C0:
                break
        stubs.append((tgt, code))
    out.append(f"#define ZH_PADMGR_VTABLE_REF 0x{PADMGR_VTABLE:X}ULL")
    out.append(f"#define ZH_PADMGR_FIRST_SLOT {PADMGR_FIRST}")
    out.append(f"#define ZH_PADMGR_NSLOTS {PADMGR_N}")
    out.append("typedef struct { uint64_t ref; uint32_t n; uint32_t w[4]; } zh_placeholder_t;")
    out.append("static const zh_placeholder_t ZH_PADMGR_PLACEHOLDERS[ZH_PADMGR_NSLOTS] = {")
    for tgt, code in stubs:
        out.append(f"    {{0x{tgt:X}ULL, {len(code)}, {{{','.join(f'0x{w:08X}' for w in code)}}}}},")
    out.append("};")
    print("\n".join(out))


if __name__ == "__main__":
    main()