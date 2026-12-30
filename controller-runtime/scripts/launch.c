// PoE2 一鍵繁中 — Steam 啟動參數用 arm64 入口（避免 Rosetta shell）。
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
  char exe[4096], real[4096], script[4200];
  uint32_t size = sizeof exe;
  if (_NSGetExecutablePath(exe, &size) != 0 || !realpath(exe, real)) {
    fprintf(stderr, "poe2-zh-controller: 找不到 launch.sh 所在位置\n");
    return 127;
  }
  char *slash = strrchr(real, '/');
  snprintf(script, sizeof script, "%.*s/launch.zsh", slash ? (int)(slash - real) : 0, real);
  char **args = calloc((size_t)argc + 2, sizeof *args);
  if (!args) return 127;
  args[0] = "/bin/zsh";
  args[1] = script;
  for (int i = 1; i < argc; i++) args[i + 1] = argv[i];
  execv("/bin/zsh", args);
  fprintf(stderr, "poe2-zh-controller: 無法執行 %s: ", script);
  perror("execv");
  return 127;
}