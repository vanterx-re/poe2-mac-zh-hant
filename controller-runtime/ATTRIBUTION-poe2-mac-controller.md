# Third-party: poe2-mac-controller

The native injection runtime under this directory is **derived from** [Hoipang/poe2-mac-controller](https://github.com/Hoipang/poe2-mac-controller) (MIT). The MIT license text is in [`LICENSE-poe2-mac-controller.txt`](LICENSE-poe2-mac-controller.txt).

PoE2 一鍵繁中 **launcher integration** (`lib/controller/*`, Swift UI, `apply.mjs` hooks, `scripts/launch.c` / `launch.zsh` beside this tree) is maintained separately and is not part of that upstream project.

## Files from poe2-mac-controller (renamed or adapted)

### `src/` (upstream `src/` → `zhctl_*`)

| Upstream | This tree |
|----------|-----------|
| `main.m` | `zhctl_main.m` |
| `resolver.h` | `zhctl_resolver.h` |
| `backend.c`, `backend.h` | `zhctl_backend.c`, `zhctl_backend.h` |
| `gates.c`, `gates.h` | `zhctl_gates.c`, `zhctl_gates.h` |
| `haptics.c`, `haptics.h` | `zhctl_haptics.c`, `zhctl_haptics.h` |
| `bundles.c`, `bundles.h` | `zhctl_bundles.c`, `zhctl_bundles.h` |
| `hwbp.c`, `hwbp.h` | `zhctl_hwbp.c`, `zhctl_hwbp.h` |
| `pads.m`, `pads.h` | `zhctl_pads.m`, `zhctl_pads.h` |
| `steam_input.c`, `steam_input.h` | `zhctl_steam_input.c`, `zhctl_steam_input.h` |
| `xdev.c`, `xdev.h` | `zhctl_xdev.c`, `zhctl_xdev.h` |
| `panel.c`, `panel.h` | `zhctl_panel.c`, `zhctl_panel.h` |
| `options.c`, `options.h` | `zhctl_options.c`, `zhctl_options.h` |
| `settings.m`, `settings.h` | `zhctl_settings.m`, `zhctl_settings.h` |
| `triggers.c`, `triggers.h` | `zhctl_triggers.c`, `zhctl_triggers.h` |
| `stats.c`, `stats.h` | `zhctl_stats.c`, `zhctl_stats.h` |
| `diag.m`, `diag.h` | `zhctl_diag.m`, `zhctl_diag.h` |
| `log.h` | `zhctl_log.h` |
| `patch.h` | `zhctl_patch.h` |

### Signatures and tooling

| Upstream | This tree |
|----------|-----------|
| `src/sigs.h` (format & masking approach) | `src/poe2zh_sigs.h` (regenerated for local builds via `tools/zh_gen_sigs.py`, seeded from this machine’s PoE 2 client) |
| `tools/gen_sigs.py` (algorithm) | `tools/zh_gen_sigs.py` |
| `tools/verify.c` | `tools/zh_verify.c` |

### `steam_input/`

The `steam_input/*.vdf` layout and manifest files are from upstream `steam_input/` (Steam Input action manifest and default layouts).

## Launcher-local pieces (not from upstream)

- `scripts/launch.c`, `scripts/launch.zsh` — PoE2 一鍵繁中 install paths and coexistence with other tools
- Prebuilt `launch.sh`, `verify`, `libpoe2zhcontroller.dylib` in this folder — built from the sources above