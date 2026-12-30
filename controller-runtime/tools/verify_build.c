#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int read_build(const char *plist_cmd, char *out, size_t outlen) {
  FILE *fp = popen(plist_cmd, "r");
  if (!fp) return -1;
  if (!fgets(out, (int)outlen, fp)) { pclose(fp); return -1; }
  pclose(fp);
  size_t n = strlen(out);
  while (n > 0 && (out[n - 1] == '\n' || out[n - 1] == '\r')) out[--n] = '\0';
  return 0;
}

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: verify <game-exe> <supported-builds.json>\n");
    return 2;
  }
  const char *exe = argv[1];
  char cmd[4096];
  snprintf(cmd, sizeof cmd,
    "/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' \"%s/../Info.plist\" 2>/dev/null",
    exe);
  char build[128];
  if (read_build(cmd, build, sizeof build)) {
    fprintf(stderr, "cannot read game build\n");
    return 3;
  }
  FILE *fp = fopen(argv[2], "r");
  if (!fp) { fprintf(stderr, "cannot read %s\n", argv[2]); return 4; }
  char line[512];
  int ok = 0;
  while (fgets(line, sizeof line, fp)) {
    if (strstr(line, build)) { ok = 1; break; }
  }
  fclose(fp);
  if (!ok) {
    fprintf(stderr, "unsupported game build %s\n", build);
    return 5;
  }
  fputs("OK\n", stdout);
  return 0;
}