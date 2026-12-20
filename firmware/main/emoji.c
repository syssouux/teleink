// emoji.c — recherche et dessin des émojis (voir emoji.h et tools/gen_emoji.py).

#include "emoji.h"

#include <string.h>

#include "photos.h"  // tk_inflate

extern const uint8_t emoji_bin_start[] asm("_binary_emoji_bin_start");
extern const uint8_t emoji_bin_end[] asm("_binary_emoji_bin_end");

#define MAX_SEQ 12

static uint16_t rd16(const uint8_t *p)
{
    return (uint16_t)(p[0] | (p[1] << 8));
}

static uint32_t rd32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

typedef struct {
    bool ok;
    int size, count;
    const uint8_t *entries, *pool, *data;
} pack_t;

static const pack_t *pack(void)
{
    static pack_t p;
    static bool done;
    if (!done) {
        done = true;
        const uint8_t *b = emoji_bin_start;
        size_t n = (size_t)(emoji_bin_end - emoji_bin_start);
        if (n >= 12 && memcmp(b, "TKE1", 4) == 0) {
            p.size = rd16(b + 4);
            p.count = rd16(b + 6);
            uint32_t npool = rd32(b + 8);
            p.entries = b + 12;
            p.pool = p.entries + (size_t)p.count * 12;
            p.data = p.pool + (size_t)npool * 4;
            p.ok = p.data <= b + n && p.size > 0 && p.size <= 96;
        }
    }
    return &p;
}

static int key_len(const pack_t *p, int i)
{
    return p->entries[i * 12 + 4];
}

static uint32_t key_cp(const pack_t *p, int i, int k)
{
    return rd32(p->pool + (size_t)(rd32(p->entries + i * 12) + (uint32_t)k) * 4);
}

bool emoji_ignorable(uint32_t cp)
{
    return cp == 0xFE0F || cp == 0xFE0E || cp == 0x200D || (cp >= 0x1F3FB && cp <= 0x1F3FF) ||
           (cp >= 0xE0020 && cp <= 0xE007F);
}

int emoji_match(const char *s, int *bytes)
{
    const pack_t *p = pack();
    if (!p->ok) return -1;
    uint32_t cps[MAX_SEQ];
    int ends[MAX_SEQ];
    int n = 0;
    const char *q = s;
    while (*q && n < MAX_SEQ) {
        uint32_t cp = gfx_utf8_next(&q);
        if (cp == 0xFE0F) {  // sélecteur de variante : absent des clés, mais consommé
            if (n) ends[n - 1] = (int)(q - s);
            continue;
        }
        cps[n] = cp;
        ends[n] = (int)(q - s);
        n++;
    }
    if (n == 0) return -1;
    // première fiche dont la séquence commence par cps[0] (fiches triées)
    int lo = 0, hi = p->count;
    while (lo < hi) {
        int mid = (lo + hi) / 2;
        if (key_cp(p, mid, 0) < cps[0]) lo = mid + 1;
        else hi = mid;
    }
    int best = -1, best_len = 0;
    for (int i = lo; i < p->count && key_cp(p, i, 0) == cps[0]; i++) {
        int len = key_len(p, i);
        if (len > n || len <= best_len) continue;
        bool same = true;
        for (int k = 1; k < len && same; k++) same = key_cp(p, i, k) == cps[k];
        if (same) {
            best = i;
            best_len = len;
        }
    }
    if (best < 0) return -1;
    *bytes = ends[best_len - 1];
    return best;
}

void emoji_draw(gfx_t *g, int n, int x, int y, int size)
{
    const pack_t *p = pack();
    if (!p->ok || n < 0 || n >= p->count || size <= 0) return;
    const uint8_t *e = p->entries + n * 12;
    uint16_t zlen = rd16(e + 6);
    uint32_t off = rd32(e + 8);
    uint8_t px[96 * 96 / 2];
    size_t raw = (size_t)p->size * p->size / 2;
    if (!tk_inflate(p->data + off, zlen, px, raw)) return;
    for (int yy = 0; yy < size; yy++) {
        int sy = yy * p->size / size;
        for (int xx = 0; xx < size; xx++) {
            int sx = xx * p->size / size;
            int i = sy * p->size + sx;
            uint8_t c = (i & 1) ? (px[i >> 1] & 0x0F) : (px[i >> 1] >> 4);
            if (c != 0x0F) gfx_pixel(g, x + xx, y + yy, c);
        }
    }
}
