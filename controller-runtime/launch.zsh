#!/bin/zsh
# PoE2 一鍵繁中手把 — Steam Launch Options 與官網版啟動共用。
set -u
here=${0:A:h}
support=${HOME}/Library/Application\ Support

load_libs() {
  local libs=()
  local -a candidates=(
    "$here/libpoe2zhcontroller.dylib"
    "$support/PoE2ZhHantLauncher/controller-runtime/libpoe2zhcontroller.dylib"
    "$support/poe2-mac-controller/libpoe2controller.dylib"
    "$support/poe2-mac-boost/libpoe2boost.dylib"
  )
  for lib in $candidates; do
    [[ -f $lib ]] || continue
    local dir=${lib:h}
    if [[ $dir == "$here" || $dir == "$support/PoE2ZhHantLauncher/controller-runtime" ]]; then
      libs+=$lib
      continue
    fi
    [[ -f $dir/peer ]] && libs+=$lib
  done
    print -n ${(j.:.)libs}
}

lib=$(load_libs)
[[ -n $lib ]] || print -u2 "poe2-zh-controller: 找不到手把函式庫"
while [[ ${1:-} == [A-Za-z_]*=* ]]; do shift; done
app=${1:-}; shift
app=${app%/}
if [[ $app != *.app ]]; then
  [[ -n $app && -x $app ]] || { print -u2 "poe2-zh-controller: 找不到遊戲：$app"; exit 1 }
  [[ -n $lib ]] && export DYLD_INSERT_LIBRARIES="$lib${DYLD_INSERT_LIBRARIES:+:$DYLD_INSERT_LIBRARIES}"
  exec "$app" "$@"
fi
[[ -d $app ]] || { print -u2 "poe2-zh-controller: 找不到遊戲：$app"; exit 1 }
envs=()
[[ -n $lib ]] && envs+=(--env "DYLD_INSERT_LIBRARIES=$lib")
for line in ${(f)"$(/usr/bin/env)"}; do
  [[ $line == (Steam|STEAM|SDL_)*=* ]] && envs+=(--env "$line")
done
exec /usr/bin/open -W -n -a "$app" "${envs[@]}" --args "$@"