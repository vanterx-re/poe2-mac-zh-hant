#!/bin/zsh
# Build controller-runtime/ artifacts bundled with the launcher.
set -euo pipefail
script_dir=${0:A:h}
tool_root=${script_dir:h}
rt="$tool_root/controller-runtime"
sdk=$(/usr/bin/xcrun --show-sdk-path)

print -- "Building controller runtime in $rt"
if [[ -f "$rt/Makefile" ]]; then
  /usr/bin/make -C "$rt" GAME_APP="${GAME_APP:-$HOME/Library/Application Support/Steam/steamapps/common/Path of Exile 2/PathOfExileClient.app}"
else
  print -u2 -- "缺少 $rt/Makefile"
  exit 1
fi

/bin/cp -f "$rt/build/launch.sh" "$rt/launch.sh"
/bin/cp -f "$rt/build/libpoe2zhcontroller.dylib" "$rt/libpoe2zhcontroller.dylib"
/bin/cp -f "$rt/build/verify" "$rt/verify"
/bin/cp -f "$rt/scripts/launch.zsh" "$rt/launch.zsh"
/bin/chmod +x "$rt/launch.sh" "$rt/launch.zsh" "$rt/verify" "$rt/libpoe2zhcontroller.dylib"
print -- "Controller runtime ready"