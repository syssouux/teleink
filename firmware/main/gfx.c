// gfx.c — primitives de dessin pour le tampon Spectra 6 (4 bits/pixel).

#include "gfx.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "board.h"
#include "emoji.h"
#include "qrcodegen.h"

void gfx_init(gfx_t *g, uint8_t *fb, int rotation)
{
    g->fb = fb;
    rotation = ((rotation % 360) + 360) % 360;
    if (rotation % 90 != 0) {
        rotation = 0;
    }
    g->rot = rotation;
    if (rotation == 90 || rotation == 270) {
        g->w = EPD_H;
        g->h = EPD_W;
    } else {
        g->w = EPD_W;
        g->h = EPD_H;
    }
}

void gfx_clear(gfx_t *g, uint8_t color)
{
    memset(g->fb, (color << 4) | color, EPD_BUF_SIZE);
}

static inline void native_set(uint8_t *fb, int nx, int ny, uint8_t c)
{
    uint8_t *p = fb + (size_t)ny * (EPD_W / 2) + (nx >> 1);
    if (nx & 1) {
        *p = (uint8_t)((*p & 0xF0) | (c & 0x0F));
    } else {
        *p = (uint8_t)((*p & 0x0F) | (c << 4));
    }
}

void gfx_pixel(gfx_t *g, int x, int y, uint8_t c)
{
    if (x < 0 || y < 0 || x >= g->w || y >= g->h) {
        return;
    }
    int nx, ny;
    switch (g->rot) {
    case 90:
        nx = y;
        ny = EPD_H - 1 - x;
        break;
    case 180:
        nx = EPD_W - 1 - x;
        ny = EPD_H - 1 - y;
        break;
    case 270:
        nx = EPD_W - 1 - y;
        ny = x;
        break;
    default:
        nx = x;
        ny = y;
        break;
    }
    native_set(g->fb, nx, ny, c);
}

void gfx_fill_rect(gfx_t *g, int x, int y, int w, int h, uint8_t c)
{
    if (x < 0) { w += x; x = 0; }
    if (y < 0) { h += y; y = 0; }
    if (x + w > g->w) w = g->w - x;
    if (y + h > g->h) h = g->h - y;
    for (int yy = y; yy < y + h; yy++) {
        for (int xx = x; xx < x + w; xx++) {
            gfx_pixel(g, xx, yy, c);
        }
    }
}

void gfx_rect(gfx_t *g, int x, int y, int w, int h, int t, uint8_t c)
{
    gfx_fill_rect(g, x, y, w, t, c);
    gfx_fill_rect(g, x, y + h - t, w, t, c);
    gfx_fill_rect(g, x, y, t, h, c);
    gfx_fill_rect(g, x + w - t, y, t, h, c);
}

void gfx_round_rect(gfx_t *g, int x, int y, int w, int h, int r, uint8_t c)
{
    if (r * 2 > h) r = h / 2;
    if (r * 2 > w) r = w / 2;
    for (int yy = 0; yy < h; yy++) {
        int inset = 0;
        int dy = -1;
        if (yy < r) dy = r - yy;
        else if (yy >= h - r) dy = yy - (h - r - 1);
        if (dy > 0) {
            // demi-largeur du cercle à cette hauteur
            int k = 0;
            while ((r - k) * (r - k) + dy * dy > r * r && k < r) k++;
            inset = k;
        }
        gfx_fill_rect(g, x + inset, y + yy, w - 2 * inset, 1, c);
    }
}

void gfx_icon(gfx_t *g, int x, int y, const tk_icon_t *icon)
{
    for (int yy = 0; yy < icon->h; yy++) {
        for (int xx = 0; xx < icon->w; xx++) {
            int i = yy * icon->w + xx;
            uint8_t b = icon->px[i >> 1];
            uint8_t c = (i & 1) ? (b & 0x0F) : (b >> 4);
            if (c != 0x0F) {
                gfx_pixel(g, x + xx, y + yy, c);
            }
        }
    }
}

// --- Texte -----------------------------------------------------------------

uint32_t gfx_utf8_next(const char **ps)
{
    const unsigned char *s = (const unsigned char *)*ps;
    uint32_t cp;
    if (s[0] < 0x80) {
        cp = s[0];
        *ps += 1;
    } else if ((s[0] & 0xE0) == 0xC0 && s[1]) {
        cp = ((uint32_t)(s[0] & 0x1F) << 6) | (s[1] & 0x3F);
        *ps += 2;
    } else if ((s[0] & 0xF0) == 0xE0 && s[1] && s[2]) {
        cp = ((uint32_t)(s[0] & 0x0F) << 12) | ((uint32_t)(s[1] & 0x3F) << 6) | (s[2] & 0x3F);
        *ps += 3;
    } else if ((s[0] & 0xF8) == 0xF0 && s[1] && s[2] && s[3]) {
        cp = ((uint32_t)(s[0] & 0x07) << 18) | ((uint32_t)(s[1] & 0x3F) << 12) |
             ((uint32_t)(s[2] & 0x3F) << 6) | (s[3] & 0x3F);
        *ps += 4;
    } else {
        cp = '?';
        *ps += 1;
    }
    return cp;
}

static const tk_glyph_t *find_glyph(const tk_font_t *f, uint32_t cp)
{
    int lo = 0, hi = f->count - 1;
    while (lo <= hi) {
        int mid = (lo + hi) / 2;
        uint32_t v = f->glyphs[mid].cp;
        if (v == cp) return &f->glyphs[mid];
        if (v < cp) lo = mid + 1;
        else hi = mid - 1;
    }
    // Lettre d'un autre alphabet : « ? » ; émoji, sélecteur de variante… : ignoré
    if (cp != '?' && cp < 0x2000) {
        return find_glyph(f, '?');
    }
    return NULL;
}

static void draw_glyph(gfx_t *g, const tk_font_t *f, const tk_glyph_t *gl, int x, int y, uint8_t c)
{
    const uint8_t *bits = f->bits + gl->off;
    int stride = (gl->w + 7) / 8;
    for (int yy = 0; yy < gl->h; yy++) {
        for (int xx = 0; xx < gl->w; xx++) {
            if (bits[yy * stride + (xx >> 3)] & (0x80 >> (xx & 7))) {
                gfx_pixel(g, x + gl->xoff + xx, y + gl->yoff + yy, c);
            }
        }
    }
}

// Taille d'un émoji dans une police : un peu plus haut que les majuscules
static int emoji_size(const tk_font_t *f)
{
    return f->ascent * 95 / 100;
}

// Peut commencer un émoji : symboles (U+2000 et au-delà), ©/® suivis de U+FE0F,
// touches de clavier (« 1️⃣ » = chiffre + U+FE0F + U+20E3).
static bool emoji_start(uint32_t cp, const char *next)
{
    if (cp >= 0x2000) return true;
    if (cp == 0xA9 || cp == 0xAE || cp == '#' || cp == '*' || (cp >= '0' && cp <= '9')) {
        uint32_t n = gfx_utf8_next(&next);
        if (n == 0xFE0F) {
            if (cp == 0xA9 || cp == 0xAE) return true;
            n = gfx_utf8_next(&next);
        }
        return n == 0x20E3;
    }
    return false;
}

int gfx_text(gfx_t *g, const tk_font_t *f, int x, int y, const char *s, uint8_t c)
{
    int x0 = x;
    while (*s) {
        const char *next = s;
        uint32_t cp = gfx_utf8_next(&next);
        if (cp == '\n') break;
        int used = 0, e = -1;
        if (emoji_start(cp, next)) e = emoji_match(s, &used);
        if (e >= 0) {
            int es = emoji_size(f);
            if (g) emoji_draw(g, e, x + 1, y - es * 86 / 100, es);
            x += es + (es > 30 ? es / 8 : 3);
            s += used;
            continue;
        }
        s = next;
        if (emoji_ignorable(cp)) continue;
        const tk_glyph_t *gl = find_glyph(f, cp);
        if (!gl) continue;
        if (g) draw_glyph(g, f, gl, x, y, c);
        x += gl->adv;
    }
    return x - x0;
}

int gfx_text_width(const tk_font_t *f, const char *s)
{
    return gfx_text(NULL, f, 0, 0, s, 0);
}

void gfx_text_center(gfx_t *g, const tk_font_t *f, int x, int w, int y, const char *s, uint8_t c)
{
    int tw = gfx_text_width(f, s);
    gfx_text(g, f, x + (w - tw) / 2, y, s, c);
}

int gfx_paragraph(gfx_t *g, const tk_font_t *f, int x, int y, int max_w, int line_gap,
                  const char *s, uint8_t c, bool center)
{
    char line[256];
    char word[128];
    size_t ll = 0;
    const char *p = s;
    while (1) {
        // lit un mot (jusqu'à espace / retour ligne / fin)
        size_t wl = 0;
        while (*p && *p != ' ' && *p != '\n' && wl < sizeof(word) - 1) {
            word[wl++] = *p++;
        }
        word[wl] = 0;
        char sep = *p;
        if (*p) p++;

        char trial[sizeof(line) + sizeof(word) + 2];
        if (ll) {
            snprintf(trial, sizeof(trial), "%s %s", line, word);
        } else {
            snprintf(trial, sizeof(trial), "%s", word);
        }
        trial[sizeof(line) - 1] = 0;  // une ligne ne dépasse jamais le tampon
        if (ll && gfx_text_width(f, trial) > max_w) {
            if (center) gfx_text_center(g, f, x, max_w, y, line, c);
            else gfx_text(g, f, x, y, line, c);
            y += f->line_h + line_gap;
            memcpy(line, word, wl + 1);
        } else {
            size_t tl = strlen(trial);  // < sizeof(line) grâce à la troncature ci-dessus
            memcpy(line, trial, tl + 1);
        }
        ll = strlen(line);

        if (sep == '\n' || sep == 0) {
            if (ll) {
                if (center) gfx_text_center(g, f, x, max_w, y, line, c);
                else gfx_text(g, f, x, y, line, c);
            }
            y += f->line_h + line_gap;
            line[0] = 0;
            ll = 0;
            if (sep == 0) break;
        }
    }
    return y;
}

// --- QR code ---------------------------------------------------------------

int gfx_qr(gfx_t *g, int x, int y, int max_side, const char *text)
{
    uint8_t *qr = malloc(qrcodegen_BUFFER_LEN_MAX);
    uint8_t *tmp = malloc(qrcodegen_BUFFER_LEN_MAX);
    int side = 0;
    if (qr && tmp &&
        qrcodegen_encodeText(text, tmp, qr, qrcodegen_Ecc_MEDIUM, qrcodegen_VERSION_MIN,
                             qrcodegen_VERSION_MAX, qrcodegen_Mask_AUTO, true)) {
        int n = qrcodegen_getSize(qr);
        int quiet = 2;
        int scale = max_side / (n + 2 * quiet);
        if (scale < 1) scale = 1;
        side = (n + 2 * quiet) * scale;
        gfx_fill_rect(g, x, y, side, side, 1 /* blanc */);
        for (int yy = 0; yy < n; yy++) {
            for (int xx = 0; xx < n; xx++) {
                if (qrcodegen_getModule(qr, xx, yy)) {
                    gfx_fill_rect(g, x + (xx + quiet) * scale, y + (yy + quiet) * scale, scale, scale, 0);
                }
            }
        }
    }
    free(qr);
    free(tmp);
    return side;
}

void gfx_rotate180(uint8_t *fb)
{
    size_t i = 0, j = EPD_BUF_SIZE - 1;
    while (i < j) {
        uint8_t a = fb[i], b = fb[j];
        fb[i] = (uint8_t)((b << 4) | (b >> 4));
        fb[j] = (uint8_t)((a << 4) | (a >> 4));
        i++;
        j--;
    }
}
