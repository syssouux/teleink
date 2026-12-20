// ui.c — mise en page des écrans du cadre (configuration, accueil, messages)
// et des petites icônes (batterie, charge, hors ligne) posées sur les photos.

#include "ui.h"

#include <stdio.h>
#include <string.h>
#include <strings.h>

#include "assets_gen.h"
#include "epd.h"

void ui_format_id(const char *id, char *out, size_t len)
{
    if (strlen(id) == 10) {
        snprintf(out, len, "%.5s-%.5s", id, id + 5);
    } else {
        snprintf(out, len, "%s", id);
    }
}

uint32_t ui_overlay_flags(const power_status_t *p, const char *battery_icon, int fails)
{
    uint32_t f = 0;
    bool never = strcmp(battery_icon, "never") == 0;
    bool always = strcmp(battery_icon, "always") == 0;
    bool on_battery = !p->plugged;
    if (on_battery && p->mv > 0 && p->mv < 3350) {
        f |= OVL_EMPTY;  // toujours signalé, même si les icônes sont masquées
    }
    if (!never) {
        if (p->charging) {
            f |= OVL_CHARGING;
        } else if (on_battery && p->pct >= 0 && p->pct <= 15) {
            f |= OVL_LOW;
        }
        if (always && !(f & OVL_CHARGING) && p->pct >= 0) {
            uint32_t bucket = (uint32_t)(p->pct >= 100 ? 4 : p->pct / 20);
            f |= OVL_LEVEL | (bucket << OVL_LEVEL_SHIFT);
        }
    }
    if (fails >= 1) {
        f |= OVL_OFFLINE;  // dernière synchronisation ratée (WiFi ou serveur)
    }
    return f;
}

// Pile dessinée : corps 76x40, borne 7x16, remplissage proportionnel
static void draw_battery(gfx_t *g, int x, int y, int pct, uint8_t fill)
{
    const int bw = 76, bh = 40, t = 5;
    gfx_round_rect(g, x, y, bw, bh, 7, EPD_BLACK);
    gfx_round_rect(g, x + t, y + t, bw - 2 * t, bh - 2 * t, 3, EPD_WHITE);
    gfx_fill_rect(g, x + bw, y + bh / 2 - 8, 7, 16, EPD_BLACK);
    int inner = bw - 2 * t - 6;
    int fw = inner * (pct < 0 ? 0 : (pct > 100 ? 100 : pct)) / 100;
    if (fw < 6 && pct > 0) fw = 6;
    if (fw > 0) {
        gfx_fill_rect(g, x + t + 3, y + t + 3, fw, bh - 2 * t - 6, fill);
    }
}

void ui_draw_overlays(gfx_t *g, uint32_t flags)
{
    const int pad = 14;
    int x = g->w - 36;  // on empile les pastilles depuis le coin haut droit
    const int y = 36;
    const int ph = 72;

    if (flags & (OVL_CHARGING | OVL_LOW | OVL_LEVEL)) {
        int pw = (flags & OVL_CHARGING) ? 150 : 116;
        x -= pw;
        gfx_round_rect(g, x - 3, y - 3, pw + 6, ph + 6, 20, EPD_BLACK);
        gfx_round_rect(g, x, y, pw, ph, 18, EPD_WHITE);
        if (flags & OVL_CHARGING) {
            draw_battery(g, x + pad, y + (ph - 40) / 2, 70, EPD_GREEN);
            gfx_icon(g, x + pw - pad - icon_bolt.w + 4, y + (ph - icon_bolt.h) / 2, &icon_bolt);
        } else if (flags & OVL_LOW) {
            draw_battery(g, x + (pw - 83) / 2, y + (ph - 40) / 2, 12, EPD_RED);
        } else {
            int bucket = (int)((flags >> OVL_LEVEL_SHIFT) & 0x7);
            int pct = 10 + bucket * 22;
            uint8_t col = bucket >= 2 ? EPD_GREEN : (bucket == 1 ? EPD_YELLOW : EPD_RED);
            draw_battery(g, x + (pw - 83) / 2, y + (ph - 40) / 2, pct, col);
        }
        x -= 22;
    }
    if (flags & OVL_OFFLINE) {
        int pw = 100;
        x -= pw;
        gfx_round_rect(g, x - 3, y - 3, pw + 6, ph + 6, 20, EPD_BLACK);
        gfx_round_rect(g, x, y, pw, ph, 18, EPD_WHITE);
        gfx_icon(g, x + (pw - icon_wifi_off.w) / 2, y + (ph - icon_wifi_off.h) / 2, &icon_wifi_off);
    }
    if (flags & OVL_EMPTY) {
        // Bandeau en bas de l'écran
        int bh = 150;
        int by = g->h - bh - 40;
        gfx_round_rect(g, 37, by - 3, g->w - 74, bh + 6, 28, EPD_BLACK);
        gfx_round_rect(g, 40, by, g->w - 80, bh, 26, EPD_WHITE);
        draw_battery(g, 80, by + (bh - 40) / 2, 4, EPD_RED);
        gfx_text(g, &font_h1, 200, by + 72, "Batterie vide", EPD_RED);
        gfx_text(g, &font_small, 200, by + 118, "Rechargez en USB-C puis appuyez sur un bouton", EPD_BLACK);
    }
}

// ---------------------------------------------------------------------------
// Illustration de fond (tools/gen_artwork.py) : 4 bits/pixel dans le repère
// logique, compressée en deflate brut, une version portrait et une paysage.

extern const uint8_t art_portrait_start[] asm("_binary_art_portrait_bin_z_start");
extern const uint8_t art_portrait_end[] asm("_binary_art_portrait_bin_z_end");
extern const uint8_t art_landscape_start[] asm("_binary_art_landscape_bin_z_start");
extern const uint8_t art_landscape_end[] asm("_binary_art_landscape_bin_z_end");

#include <stdlib.h>
#ifdef TK_HOST
#define art_alloc(n) malloc(n)
#else
#include "esp_heap_caps.h"
#define art_alloc(n) heap_caps_malloc((n), MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT)
#endif

static void draw_artwork(gfx_t *g)
{
    bool land = g->w > g->h;
    const uint8_t *src = land ? art_landscape_start : art_portrait_start;
    size_t n = (size_t)((land ? art_landscape_end : art_portrait_end) - src);
    uint8_t *tmp = art_alloc(EPD_BUF_SIZE);
    if (!tmp || !tk_inflate(src, n, tmp, EPD_BUF_SIZE)) {
        free(tmp);
        gfx_clear(g, EPD_WHITE);
        return;
    }
    if (g->rot == 0) {
        memcpy(g->fb, tmp, EPD_BUF_SIZE);
    } else {
        const int stride = g->w / 2;
        for (int y = 0; y < g->h; y++) {
            const uint8_t *row = tmp + (size_t)y * stride;
            for (int x = 0; x < g->w; x++) {
                uint8_t b = row[x >> 1];
                gfx_pixel(g, x, y, (x & 1) ? (b & 0x0F) : (b >> 4));
            }
        }
    }
    free(tmp);
}

// Carte blanche aux coins arrondis posée en bas de l'illustration
static void card(gfx_t *g, int x, int y, int w, int h)
{
    gfx_round_rect(g, x - 4, y - 4, w + 8, h + 8, 44, EPD_BLACK);
    gfx_round_rect(g, x, y, w, h, 40, EPD_WHITE);
}

// Titre précédé du cœur TeleInk ; réduit la police si le texte est trop long.
static void card_title(gfx_t *g, int x, int y, int max_w, const char *text, uint8_t color)
{
    const tk_font_t *f = &font_h1;
    int avail = max_w - icon_heart.w - 22;
    char buf[64];
    snprintf(buf, sizeof(buf), "%s", text);
    if (gfx_text_width(f, buf) > avail) {
        f = &font_body;
        // encore trop long : on coupe (sur une frontière UTF-8) et on ajoute « … »
        size_t n = strlen(buf);
        while (n > 0 && gfx_text_width(f, buf) > avail) {
            do {
                n--;
            } while (n > 0 && ((unsigned char)buf[n] & 0xC0) == 0x80);
            while (n > 0 && buf[n - 1] == ' ') n--;
            snprintf(buf + n, sizeof(buf) - n, "…");
        }
    }
    gfx_icon(g, x, y - (f == &font_h1 ? 56 : 46), &icon_heart);
    gfx_text(g, f, x + icon_heart.w + 22, y, buf, color);
}

void ui_setup_screen(gfx_t *g, const char *app_url)
{
    draw_artwork(g);
    bool land = g->w > g->h;
    const int m = 60;
    int cw = g->w - 2 * m;
    int ch = land ? 290 : 340;
    int cx = m, cy = g->h - m - ch;
    card(g, cx, cy, cw, ch);

    int qr_area = 0;
    if (app_url && app_url[0]) {
        // QR discret vers la page de téléchargement de l'appli
        const int qmax = land ? 200 : 220;
        int qx = cx + cw - 48 - qmax;
        int side = gfx_qr(g, qx, cy + 26, qmax, app_url);
        if (side > 0) {
            gfx_text_center(g, &font_small, qx - 40, side + 80, cy + 26 + side + 40, "Pas encore l’appli\u00a0?",
                            EPD_BLACK);
            qr_area = side + 80;
        }
    }
    int tx = cx + 56;
    int tw = cw - 112 - qr_area;
    int y = cy + (land ? 100 : 110);
    card_title(g, tx, y, tw, "Bonjour\u00a0!", EPD_BLACK);
    gfx_paragraph(g, &font_body, tx, y + 78, tw, 10,
                  "Ouvrez l’appli TeleInk à côté du cadre pour le connecter à votre WiFi.", EPD_BLACK, false);
}

void ui_welcome_screen(gfx_t *g, const tk_settings_t *s, const char *refresh_time)
{
    draw_artwork(g);
    bool land = g->w > g->h;
    const int m = 60;
    int cw = g->w - 2 * m;
    int ch = land ? 280 : 350;
    int cx = m, cy = g->h - m - ch;
    card(g, cx, cy, cw, ch);

    int tx = cx + 56;
    int tw = cw - 112;
    int y = cy + 100;
    card_title(g, tx, y, tw, s->name[0] ? s->name : "Votre cadre TeleInk", EPD_BLACK);
    gfx_paragraph(g, &font_body, tx, y + 76, tw, 10,
                  "Prêt\u00a0! Envoyez une première photo depuis l’appli TeleInk.", EPD_BLACK, false);
    char foot[80];
    snprintf(foot, sizeof(foot), "Une nouvelle photo chaque jour à %s",
             (refresh_time && refresh_time[0]) ? refresh_time : "07:00");
    gfx_text(g, &font_small, tx, cy + ch - 44, foot, EPD_BLUE);
}

// ---------------------------------------------------------------------------
// Bandeau du bas : message, date, météo

static const char *const WEEKDAYS[] = {"lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"};
static const char *const MONTHS[] = {"janvier", "février", "mars", "avril", "mai", "juin",
                                     "juillet", "août", "septembre", "octobre", "novembre", "décembre"};

static void civil_from_days(int64_t z, int *y, int *m, int *d)
{
    // H. Hinnant, « chrono-compatible low-level date algorithms »
    z += 719468;
    int64_t era = (z >= 0 ? z : z - 146096) / 146097;
    int64_t doe = z - era * 146097;
    int64_t yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    int64_t yy = yoe + era * 400;
    int64_t doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    int64_t mp = (5 * doy + 2) / 153;
    *d = (int)(doy - (153 * mp + 2) / 5 + 1);
    *m = (int)(mp < 10 ? mp + 3 : mp - 9);
    *y = (int)(yy + (*m <= 2));
}

bool ui_band_prepare(ui_band_t *b, const tk_settings_t *s, const tk_photo_t *p, const tk_weather_t *w,
                     int64_t now_utc)
{
    memset(b, 0, sizeof(*b));
    char date[48] = "";
    int32_t ymd = 0;
    if (now_utc > 1600000000) {
        int64_t local = now_utc + store_tz_offset(s, now_utc);
        int64_t days = local >= 0 ? local / 86400 : (local - 86399) / 86400;
        int y, m, d;
        civil_from_days(days, &y, &m, &d);
        int wd = (int)(((days % 7) + 7 + 3) % 7);  // 1er janvier 1970 = jeudi
        ymd = y * 10000 + m * 100 + d;
        snprintf(date, sizeof(date), "%s %d %s", WEEKDAYS[wd], d, MONTHS[m - 1]);
    }
    bool want_date = s->show_date && date[0];
    if (s->show_caption && p && p->caption[0]) {
        b->is_caption = true;
        snprintf(b->primary, sizeof(b->primary), "« %s »", p->caption);
        if (p->sender[0] && want_date) {
            snprintf(b->secondary, sizeof(b->secondary), "%s · %s", p->sender, date);
        } else if (p->sender[0]) {
            snprintf(b->secondary, sizeof(b->secondary), "%s", p->sender);
        } else if (want_date) {
            snprintf(b->secondary, sizeof(b->secondary), "%s", date);
        }
    } else if (want_date) {
        snprintf(b->primary, sizeof(b->primary), "%s", date);
        b->primary[0] = (char)(b->primary[0] - 'a' + 'A');  // « Jeudi 29 octobre »
    }
    int code, tmin, tmax;
    if (s->wx_enabled && w && ymd && weather_for_day(w, s->wx_lat_e4, s->wx_lon_e4, ymd, &code, &tmin, &tmax)) {
        b->weather = true;
        b->wx_icon = weather_icon(code);
        b->wx_min = tmin;
        b->wx_max = tmax;
    }
    return b->primary[0] || b->weather;
}

uint32_t ui_band_hash(const ui_band_t *b)
{
    if (!b->primary[0] && !b->weather) return 0;
    uint32_t h = 2166136261u;  // FNV-1a
    const char *parts[] = {b->primary, b->secondary};
    for (int k = 0; k < 2; k++) {
        for (const char *c = parts[k]; *c; c++) h = (h ^ (uint8_t)*c) * 16777619u;
        h = (h ^ 0xFF) * 16777619u;
    }
    int vals[] = {b->weather, b->wx_icon, b->wx_min, b->wx_max, b->is_caption};
    for (int k = 0; k < 5; k++) h = (h ^ (uint32_t)(vals[k] & 0xFF)) * 16777619u;
    return h ? h : 1;
}

#define BAND_LINE 192

static void copy_line(char *dst, size_t n, const char *src)
{
    size_t l = strnlen(src, n - 1);
    while (l > 0 && l < strlen(src) && ((unsigned char)src[l] & 0xC0) == 0x80) l--;  // frontière UTF-8
    memcpy(dst, src, l);
    dst[l] = 0;
}

// Raccourcit sur une frontière UTF-8 et ajoute « … » jusqu'à tenir dans max_w.
static void ellipsize(const tk_font_t *f, char *buf, size_t cap, int max_w, bool force)
{
    if (!force && gfx_text_width(f, buf) <= max_w) return;
    size_t n = strlen(buf);
    char tmp[BAND_LINE + 4];
    if (n > BAND_LINE - 1) n = BAND_LINE - 1;
    while (1) {
        memcpy(tmp, buf, n);
        memcpy(tmp + n, "…", sizeof("…"));  // 3 octets + zéro final
        if (n == 0 || gfx_text_width(f, tmp) <= max_w) break;
        do {
            n--;
        } while (n > 0 && ((unsigned char)buf[n] & 0xC0) == 0x80);
        while (n > 0 && buf[n - 1] == ' ') n--;
    }
    copy_line(buf, cap, tmp);
}

// Coupe le texte en lignes (au plus max_lines) ; *cut si tout ne tient pas.
static int wrap_text(const tk_font_t *f, const char *s, int max_w, char out[][BAND_LINE], int max_lines, bool *cut)
{
    int n = 0;
    out[0][0] = 0;
    *cut = false;
    const char *p = s;
    while (*p) {
        const char *ws = p;
        while (*p && *p != ' ') p++;
        int wl = (int)(p - ws);
        while (*p == ' ') p++;
        char trial[BAND_LINE * 2];
        if (out[n][0]) {
            snprintf(trial, sizeof(trial), "%s %.*s", out[n], wl, ws);
        } else {
            snprintf(trial, sizeof(trial), "%.*s", wl, ws);
        }
        if (!out[n][0] || gfx_text_width(f, trial) <= max_w) {
            copy_line(out[n], BAND_LINE, trial);
        } else if (n + 1 < max_lines) {
            n++;
            if (wl > BAND_LINE - 1) wl = BAND_LINE - 1;
            memcpy(out[n], ws, (size_t)wl);
            out[n][wl] = 0;
        } else {
            *cut = true;
            break;
        }
    }
    return out[0][0] ? n + 1 : 0;
}

void ui_draw_band(gfx_t *g, const ui_band_t *b)
{
    const int m = 44, pad = 24;
    const tk_icon_t *ic = b->weather ? icon_wx[b->wx_icon & 7] : NULL;
    char tmin[12], tmax[12];
    int wx_w = 0;
    if (ic) {
        snprintf(tmin, sizeof(tmin), "%d°", b->wx_min);
        snprintf(tmax, sizeof(tmax), "%d°", b->wx_max);
        wx_w = ic->w + 14 + gfx_text_width(&font_band, tmin) + gfx_text_width(&font_band, " / ") +
               gfx_text_width(&font_band, tmax);
    }
    int left_w = g->w - 2 * m - (ic ? wx_w + 40 : 0);

    // Message (Lora italique) ou date (Nunito) : 2 lignes au plus, police réduite si besoin
    const tk_font_t *pf = b->is_caption ? &font_note : &font_band;
    const tk_font_t *pf_small = b->is_caption ? &font_note_s : &font_body;
    char lines[3][BAND_LINE];
    int nl = 0;
    if (b->primary[0]) {
        // deux lignes en grand ; sinon jusqu'à trois lignes en plus petit
        bool cut;
        nl = wrap_text(pf, b->primary, left_w, lines, 2, &cut);
        if (cut) {
            pf = pf_small;
            nl = wrap_text(pf, b->primary, left_w, lines, b->is_caption ? 3 : 2, &cut);
        }
        for (int i = 0; i < nl; i++) {
            ellipsize(pf, lines[i], BAND_LINE, left_w, cut && i == nl - 1);
        }
    }
    bool sec = b->secondary[0] != 0;
    char secbuf[BAND_LINE];
    snprintf(secbuf, sizeof(secbuf), "%s", b->secondary);
    if (sec) ellipsize(&font_small, secbuf, sizeof(secbuf), left_w, false);

    int content_h = nl * pf->line_h + (sec ? 6 + font_small.line_h : 0);
    int inner = content_h;
    if (ic && ic->h > inner) inner = ic->h;
    int band_h = inner + 2 * pad;
    int y0 = g->h - band_h;
    gfx_fill_rect(g, 0, y0, g->w, band_h, EPD_WHITE);

    int ty = y0 + (band_h - content_h) / 2;
    for (int i = 0; i < nl; i++) {
        gfx_text(g, pf, m, ty + pf->ascent - (pf->line_h - pf->ascent) / 3 + i * pf->line_h, lines[i], EPD_BLACK);
    }
    if (sec) {
        int by = ty + nl * pf->line_h + 6 + font_small.ascent - (font_small.line_h - font_small.ascent) / 3;
        gfx_text(g, &font_small, m, by, secbuf, EPD_BLUE);
    }
    if (ic) {
        int x = g->w - m - wx_w;
        gfx_icon(g, x, y0 + (band_h - ic->h) / 2, ic);
        x += ic->w + 14;
        int base = y0 + band_h / 2 + font_band.ascent * 36 / 100;  // chiffres centrés verticalement
        x += gfx_text(g, &font_band, x, base, tmin, EPD_BLUE);
        x += gfx_text(g, &font_band, x, base, " / ", EPD_BLACK);
        gfx_text(g, &font_band, x, base, tmax, EPD_RED);
    }
}
