#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int plist_for_exe(const char *exe, char *plist, size_t plistlen) {
  char resolved[PATH_MAX];
  if (!realpath(exe, resolved)) return -1;
  char *slash = strrchr(resolved, '/');
  if (!slash) return -1;
  size_t prefix = (size_t)(slash - resolved);
  if (prefix + 20 >= plistlen) return -1;
  memcpy(plist, resolved, prefix);
  strcpy(plist + prefix, "/../Info.plist");
  char normalized[PATH_MAX];
  if (!realpath(plist, normalized)) return -1;
  strncpy(plist, normalized, plistlen);
  plist[plistlen - 1] = '\0';
  return 0;
}

static int read_build(const char *plist, char *out, size_t outlen) {
  char *argv[] = { "/usr/libexec/PlistBuddy", "-c", "Print :CFBundleVersion", (char *)plist, NULL };
  FILE *fp = NULL;
  size_t cap = 0;
  char *line = NULL;
  ssize_t n = 0;
  int status = -1;
  /* popen is not available for argv arrays; use a small posix_spawn-free approach */
  char cmd[PATH_MAX + 80];
  snprintf(cmd, sizeof cmd, "/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' '%s'", plist);
  fp = popen(cmd, "r");
  if (!fp) return -1;
  n = getline(&line, &cap, fp);
  status = pclose(fp);
  if (n <= 0 || status != 0) { free(line); return -1; }
  while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = '\0';
  strncpy(out, line, outlen);
  out[outlen - 1] = '\0';
  free(line);
  return 0;
}

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: verify <game-exe> <supported-builds.json>\n");
    return 2;
  }
  char plist[PATH_MAX];
  if (plist_for_exe(argv[1], plist, sizeof plist)) {
    fprintf(stderr, "cannot find Info.plist for %s\n", argv[1]);
    return 3;
  }
  char build[128];
  if (read_build(plist, build, sizeof build)) {
    fprintf(stderr, "cannot read game build from %s\n", plist);
    return 4;
  }
  FILE *fp = fopen(argv[2], "r");
  if (!fp) { fprintf(stderr, "cannot read %s\n", argv[2]); return 5; }
  char line[512];
  int ok = 0;
  while (fgets(line, sizeof line, fp)) {
    if (strstr(line, build)) { ok = 1; break; }
  }
  fclose(fp);
  if (!ok) {
    fprintf(stderr, "unsupported game build %s\n", build);
    return 6;
  }
  fputs("OK\n", stdout);
  return 0;
}