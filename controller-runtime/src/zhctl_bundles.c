// Game data reader: see bundles.h.
#include "zhctl_bundles.h"

#include <ctype.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <sys/stat.h>
#include <unistd.h>

enum { HDR_SIZE = 60, HDR_RAW_SIZE = 20, HDR_CHUNKS = 36, HDR_GRANULE = 40, MAX_CHUNK = 1 << 24, SLACK = 64,
       GGPK_HDR = 28, GGPK_NAME_MAX = 1000, GGPK_CHILD_MAX = 1 << 20 };

typedef struct {
    int fd;
    uint64_t base;  // offset of this bundle inside fd (0 for a loose file)
    uint64_t size;  // bytes available from base
    bool own;  // close fd in bundle_close
    uint64_t raw_size;
    uint32_t chunks, granule;
    uint64_t *at;  // offset of each chunk from base, plus one past the last
} bundle_t;

typedef struct {
    char kind[5];
    uint64_t off, data_off, data_len;
    uint32_t child_count, name_len;
    uint32_t name[GGPK_NAME_MAX];  // UTF-32LE, including the terminator
} ggpk_rec_t;

struct gb {
    char dir[1024];  // <game folder>/Bundles2
    const char *source;  // "Bundles2" or "Content.ggpk"
    int ggpk_fd;  // Content.ggpk, or -1 when reading loose Bundles2 files
    uint64_t bundles_dir;  // GGPK offset of the Bundles2 directory
    gb_decompress_fn decompress;
    void *mem;  // the decoder's working memory, as the game gives it one per thread
    intptr_t mem_size;
    uint8_t *index;  // the decompressed index front: bundle table, then file table
    uint32_t nbundles;
    const uint8_t **name_at;  // each bundle's (name length, name)
    const uint8_t *files;  // file table: (hash u64, bundle u32, offset u32, size u32) each
    size_t nfiles;
};

static uint32_t u32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t u64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }

uint64_t gb_hash(const char *path) {  // MurmurHash64A, seed 0x1337b33f, of the lowercase UTF-8 path
    size_t len = strlen(path);
    uint8_t *s = malloc(len + 1);
    if (!s) return 0;
    for (size_t i = 0; i < len; i++) s[i] = (uint8_t)tolower((unsigned char)path[i]);
    const uint64_t m = 0xc6a4a7935bd1e995ull;
    uint64_t h = 0x1337b33full ^ (len * m);
    size_t i = 0;
    for (; i + 8 <= len; i += 8) {
        uint64_t k = u64(s + i);
        k *= m; k ^= k >> 47; k *= m;
        h ^= k; h *= m;
    }
    size_t rest = len & 7;
    if (rest) {
        for (size_t j = rest; j-- > 0;) h ^= (uint64_t)s[i + j] << (8 * j);
        h *= m;
    }
    h ^= h >> 47; h *= m; h ^= h >> 47;
    free(s);
    return h;
}

static bool full_pread(int fd, void *buf, size_t n, off_t at) {
    for (size_t done = 0; done < n;) {
        ssize_t r = pread(fd, (uint8_t *)buf + done, n - done, at + (off_t)done);
        if (r <= 0) return false;
        done += (size_t)r;
    }
    return true;
}

static void bundle_close(bundle_t *b) {
    if (b->own && b->fd >= 0) close(b->fd);
    free(b->at);
    *b = (bundle_t){.fd = -1};
}

static bool bundle_pread(const bundle_t *b, void *buf, size_t n, uint64_t at) {
    if (at > b->size || n > b->size - at) return false;
    if (b->base > (uint64_t)LLONG_MAX - at) return false;
    return full_pread(b->fd, buf, n, (off_t)(b->base + at));
}

static bool bundle_open_at(bundle_t *b, int fd, uint64_t base, uint64_t size, bool own) {
    *b = (bundle_t){.fd = fd, .base = base, .size = size, .own = own};
    uint8_t h[HDR_SIZE];
    if (b->fd < 0 || !bundle_pread(b, h, sizeof h, 0)) { bundle_close(b); return false; }
    b->raw_size = u64(h + HDR_RAW_SIZE);
    b->chunks = u32(h + HDR_CHUNKS);
    b->granule = u32(h + HDR_GRANULE);
    if (!b->chunks || b->chunks > (1u << 20) || !b->granule || b->granule > MAX_CHUNK ||
        b->raw_size > (uint64_t)b->chunks * b->granule || b->raw_size <= (uint64_t)(b->chunks - 1) * b->granule) {
        bundle_close(b);
        return false;
    }
    uint32_t *sizes = malloc((size_t)b->chunks * 4);
    b->at = malloc(((size_t)b->chunks + 1) * 8);
    bool ok = sizes && b->at && bundle_pread(b, sizes, (size_t)b->chunks * 4, HDR_SIZE);
    if (ok) {
        uint64_t at = HDR_SIZE + (uint64_t)b->chunks * 4;
        for (uint32_t i = 0; i < b->chunks; i++) {
            b->at[i] = at;
            ok &= sizes[i] > 0 && sizes[i] <= MAX_CHUNK;
            at += sizes[i];
        }
        b->at[b->chunks] = at;
        ok &= at <= b->size;
    }
    free(sizes);
    if (!ok) bundle_close(b);
    return ok;
}

static bool bundle_open(bundle_t *b, const char *file) {
    int fd = open(file, O_RDONLY | O_CLOEXEC);
    struct stat st;
    if (fd < 0 || fstat(fd, &st) || st.st_size < 0) {
        if (fd >= 0) close(fd);
        *b = (bundle_t){.fd = -1};
        return false;
    }
    return bundle_open_at(b, fd, 0, (uint64_t)st.st_size, true);
}

static uint32_t chunk_raw(const bundle_t *b, uint32_t i) {
    return i + 1 < b->chunks ? b->granule : (uint32_t)(b->raw_size - (uint64_t)i * b->granule);
}

// Bytes [from, from + n) of the decompressed bundle into out.
static bool bundle_slice(gb_t *g, const bundle_t *b, uint64_t from, size_t n, uint8_t *out) {
    if (from + n > b->raw_size) return false;
    uint8_t *comp = malloc(MAX_CHUNK + SLACK), *raw = malloc((size_t)b->granule + SLACK);
    bool ok = comp && raw;
    for (uint32_t i = (uint32_t)(from / b->granule); ok && n; i++) {
        uint64_t start = (uint64_t)i * b->granule;
        uint32_t want = chunk_raw(b, i), clen = (uint32_t)(b->at[i + 1] - b->at[i]);
        ok = bundle_pread(b, comp, clen, b->at[i]);
        if (ok) ok = g->decompress(comp, clen, raw, want, 0, 0, 0, NULL, 0, NULL, NULL, g->mem, g->mem_size, 3) == want;
        if (!ok) break;
        size_t off = (size_t)(from - start), take = want - off < n ? want - off : n;
        memcpy(out, raw + off, take);
        out += take; from += take; n -= take;
    }
    free(comp);
    free(raw);
    return ok;
}

static bool ggpk_read(int fd, void *buf, size_t n, uint64_t at) {
    if (at > (uint64_t)LLONG_MAX) return false;
    return full_pread(fd, buf, n, (off_t)at);
}

static bool ggpk_record(int fd, uint64_t file_size, uint64_t off, ggpk_rec_t *r) {
    uint8_t h[48];
    if (off > file_size || file_size - off < 16 || !ggpk_read(fd, h, 16, off)) return false;
    uint32_t rec_len = u32(h), name_len = u32(h + 8);
    memcpy(r->kind, h + 4, 4);
    r->kind[4] = 0;
    bool dir = !memcmp(r->kind, "PDIR", 4), file = !memcmp(r->kind, "FILE", 4);
    if ((!dir && !file) || name_len < 1 || name_len > GGPK_NAME_MAX) return false;
    uint32_t head = dir ? 48 : 44;
    if (rec_len < head + name_len * 4 || off + rec_len > file_size) return false;
    if (dir && !ggpk_read(fd, h, 48, off)) return false;
    r->off = off;
    r->name_len = name_len;
    r->child_count = dir ? u32(h + 12) : 0;
    r->data_off = off + head + (uint64_t)name_len * 4;
    r->data_len = off + rec_len - r->data_off;
    if (r->child_count > GGPK_CHILD_MAX || (uint64_t)r->child_count * 12 > r->data_len) return false;
    if (!ggpk_read(fd, r->name, (size_t)name_len * 4, off + head)) return false;
    return r->name[name_len - 1] == 0;
}

static bool ggpk_name_eq(const ggpk_rec_t *r, const char *want) {
    size_t i = 0;
    for (; i + 1 < r->name_len; i++) {
        unsigned char c = (unsigned char)want[i];
        if (!c) return false;
        uint32_t a = r->name[i];
        if (a >= 'A' && a <= 'Z') a += 32;
        if (c >= 'A' && c <= 'Z') c = (unsigned char)(c + 32);
        if (a != c) return false;
    }
    return want[i] == 0;
}

static bool ggpk_child(int fd, uint64_t file_size, const ggpk_rec_t *dir, const char *name, ggpk_rec_t *out) {
    if (memcmp(dir->kind, "PDIR", 4) || !dir->child_count) return false;
    uint8_t *entries = malloc((size_t)dir->child_count * 12);
    if (!entries || !ggpk_read(fd, entries, (size_t)dir->child_count * 12, dir->data_off)) { free(entries); return false; }
    bool found = false;
    for (uint32_t i = 0; i < dir->child_count && !found; i++) {
        uint64_t child = u64(entries + i * 12 + 4);
        if (ggpk_record(fd, file_size, child, out) && ggpk_name_eq(out, name)) found = true;
    }
    free(entries);
    return found;
}

static bool ggpk_file_size(int fd, uint64_t *size) {
    struct stat st;
    if (fstat(fd, &st) || st.st_size < GGPK_HDR) return false;
    *size = (uint64_t)st.st_size;
    return true;
}

// Bundles2/<rel> as a GGPK FILE. rel uses '/' between nested directories.
static bool ggpk_bundles_file(const gb_t *g, const char *rel, uint64_t *data_off, uint64_t *data_len) {
    uint64_t file_size;
    ggpk_rec_t rec;
    if (g->ggpk_fd < 0 || !ggpk_file_size(g->ggpk_fd, &file_size) ||
        !ggpk_record(g->ggpk_fd, file_size, g->bundles_dir, &rec)) return false;
    char part[256];
    while (*rel) {
        const char *slash = strchr(rel, '/');
        size_t n = slash ? (size_t)(slash - rel) : strlen(rel);
        if (!n || n >= sizeof part) return false;
        memcpy(part, rel, n);
        part[n] = 0;
        if (!strcmp(part, ".") || !strcmp(part, "..")) return false;
        ggpk_rec_t child;
        if (!ggpk_child(g->ggpk_fd, file_size, &rec, part, &child)) return false;
        rec = child;
        rel += n;
        if (*rel == '/') {
            if (!rel[1] || memcmp(rec.kind, "PDIR", 4)) return false;
            rel++;
        }
    }
    if (memcmp(rec.kind, "FILE", 4)) return false;
    *data_off = rec.data_off;
    *data_len = rec.data_len;
    return true;
}

static bool ggpk_open(gb_t *g, const char *game_dir, bundle_t *ix, char *why, size_t why_len) {
    char path[1100];
    snprintf(path, sizeof path, "%s/Content.ggpk", game_dir);
    g->ggpk_fd = open(path, O_RDONLY | O_CLOEXEC);
    uint64_t file_size = 0;
    uint8_t hdr[GGPK_HDR];
    ggpk_rec_t root, bundles, index;
    if (g->ggpk_fd < 0 || !ggpk_file_size(g->ggpk_fd, &file_size) || !ggpk_read(g->ggpk_fd, hdr, sizeof hdr, 0) ||
        memcmp(hdr + 4, "GGPK", 4) || u32(hdr + 8) != 4) {
        snprintf(why, why_len, "can't read Content.ggpk");
        return false;
    }
    if (!ggpk_record(g->ggpk_fd, file_size, u64(hdr + 12), &root) || memcmp(root.kind, "PDIR", 4) ||
        !ggpk_child(g->ggpk_fd, file_size, &root, "Bundles2", &bundles) || memcmp(bundles.kind, "PDIR", 4) ||
        !ggpk_child(g->ggpk_fd, file_size, &bundles, "_.index.bin", &index) || memcmp(index.kind, "FILE", 4)) {
        snprintf(why, why_len, "can't read Content.ggpk Bundles2/_.index.bin");
        return false;
    }
    g->bundles_dir = bundles.off;
    g->source = "Content.ggpk";
    if (!bundle_open_at(ix, g->ggpk_fd, index.data_off, index.data_len, false)) {
        snprintf(why, why_len, "can't read Content.ggpk Bundles2/_.index.bin");
        return false;
    }
    return true;
}

gb_t *gb_open(const char *game_dir, gb_decompress_fn decompress, gb_memsize_fn memsize, char *why, size_t why_len) {
#define FAIL(...) do { snprintf(why, why_len, __VA_ARGS__); gb_close(g); bundle_close(&ix); return NULL; } while (0)
    bundle_t ix = {.fd = -1};
    gb_t *g = calloc(1, sizeof *g);
    if (!g) FAIL("out of memory");
    g->ggpk_fd = -1;
    snprintf(g->dir, sizeof g->dir, "%s/Bundles2", game_dir);
    g->decompress = decompress;
    g->mem_size = memsize ? memsize(-1, -1) : 0;  // as the game does: enough for any compressor and size
    if (g->mem_size < 0 || g->mem_size > (256 << 20)) FAIL("unexpected decoder memory size %ld", (long)g->mem_size);
    if (g->mem_size && !(g->mem = malloc((size_t)g->mem_size))) FAIL("out of memory");
    char file[1100], pack[1100];
    snprintf(file, sizeof file, "%s/_.index.bin", g->dir);
    snprintf(pack, sizeof pack, "%s/Content.ggpk", game_dir);
    if (!access(file, F_OK)) {
        g->source = "Bundles2";
        if (!bundle_open(&ix, file)) FAIL("can't read %s", file);
    } else if (!access(pack, F_OK)) {
        char gwhy[256] = "";
        if (!ggpk_open(g, game_dir, &ix, gwhy, sizeof gwhy)) FAIL("%s", gwhy[0] ? gwhy : "can't read Content.ggpk");
    } else {
        FAIL("can't read %s", file);
    }
    // Bundle table, then file table: read the decompressed index front in growing steps.
    size_t have = 0, cap = 0;
    uint8_t *d = NULL;
#define NEED(n) do { size_t need_ = (n); if (need_ > ix.raw_size) FAIL("index too short"); \
        if (need_ > have) { size_t to_ = need_ + (4u << 20) < ix.raw_size ? need_ + (4u << 20) : (size_t)ix.raw_size; \
            if (to_ > cap) { uint8_t *nd_ = realloc(d, to_); if (!nd_) { free(d); FAIL("out of memory"); } d = nd_; cap = to_; } \
            if (!bundle_slice(g, &ix, have, to_ - have, d + have)) { free(d); FAIL("can't decompress the index"); } \
            have = to_; } } while (0)
    NEED(4);
    g->nbundles = u32(d);
    if (g->nbundles > (1u << 20)) { free(d); FAIL("bad bundle count"); }
    size_t o = 4;
    for (uint32_t i = 0; i < g->nbundles; i++) {
        NEED(o + 4);
        uint32_t len = u32(d + o);
        if (len > 4096) { free(d); FAIL("bad bundle name"); }
        o += 4 + len + 4;
    }
    NEED(o + 4);
    g->nfiles = u32(d + o);
    size_t files_at = o + 4, files_len = g->nfiles * 20;
    if (g->nfiles > (1u << 24)) { free(d); FAIL("bad file count"); }
    NEED(files_at + files_len);
    g->index = d;
    g->files = d + files_at;
    g->name_at = malloc(((size_t)g->nbundles + 1) * sizeof *g->name_at);
    if (!g->name_at) FAIL("out of memory");
    for (uint32_t i = 0, p = 4; i < g->nbundles; i++) { g->name_at[i] = d + p; p += 4 + u32(d + p) + 4; }
    bundle_close(&ix);
    return g;
#undef NEED
#undef FAIL
}

uint8_t *gb_read(gb_t *g, const char *path, size_t *size) {
    uint64_t h = gb_hash(path);
    const uint8_t *e = NULL;
    for (size_t i = 0; i < g->nfiles && !e; i++) if (u64(g->files + i * 20) == h) e = g->files + i * 20;
    if (!e) return NULL;
    uint32_t bi = u32(e + 8), off = u32(e + 12), len = u32(e + 16);
    if (bi >= g->nbundles || len > (256u << 20)) return NULL;
    const uint8_t *n = g->name_at[bi];
    bundle_t b;
    if (g->ggpk_fd >= 0) {
        char rel[1400];
        uint64_t data_off, data_len;
        snprintf(rel, sizeof rel, "%.*s.bundle.bin", (int)u32(n), (const char *)n + 4);
        if (!ggpk_bundles_file(g, rel, &data_off, &data_len) ||
            !bundle_open_at(&b, g->ggpk_fd, data_off, data_len, false)) return NULL;
    } else {
        char file[1400];
        snprintf(file, sizeof file, "%s/%.*s.bundle.bin", g->dir, (int)u32(n), (const char *)n + 4);
        if (!bundle_open(&b, file)) return NULL;
    }
    uint8_t *out = malloc(len ? len : 1);
    if (out && !bundle_slice(g, &b, off, len, out)) { free(out); out = NULL; }
    bundle_close(&b);
    if (out && size) *size = len;
    return out;
}

size_t gb_files(const gb_t *g) { return g ? g->nfiles : 0; }

const char *gb_source(const gb_t *g) { return g && g->source ? g->source : ""; }

void gb_close(gb_t *g) {
    if (!g) return;
    if (g->ggpk_fd >= 0) close(g->ggpk_fd);
    free(g->mem);
    free(g->index);
    free(g->name_at);
    free(g);
}
