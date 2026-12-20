// gfx.h — dessin dans le tampon 4 bits du panneau, avec rotation logique.
//
// Repère natif : 1200 x 1600 (portrait), origine en haut à gauche du panneau.
// Rotation r = angle (horaire) dont le cadre est tourné physiquement :
//   r=0   : portrait      (largeur logique 1200, hauteur 1600)
//   r=90  : paysage       (1600 x 1200), le haut natif est à droite
//   r=180 : portrait inversé
//   r=270 : paysage inversé, le haut natif est à gauche
// L'appli applique exactement la même convention pour préparer les photos.
#pragma once

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    uint32_t cp;      // point de code Unicode
    uint16_t w, h;    // taille du bitmap
    int16_t xoff;     // décalage horizontal depuis l'origine
    int16_t yoff;     // décalage vertical depuis la ligne de base (négatif = au-dessus)
    uint16_t adv;     // avance horizontale
    uint32_t off;     // position dans le tableau de bits
} tk_glyph_t;

typedef struct {
    uint16_t line_h;
    uint16_t ascent;
    uint16_t count;
    const tk_glyph_t *glyphs;
    const uint8_t *bits;
} tk_font_t;

typedef struct {
    uint16_t w, h;
    const uint8_t *px;  // 2 pixels par octet, 0xF = transparent
} tk_icon_t;

typedef struct {
    uint8_t *fb;
    int rot;   // 0, 90, 180, 270
    int w, h;  // dimensions logiques
} gfx_t;

void gfx_init(gfx_t *g, uint8_t *fb, int rotation);
void gfx_clear(gfx_t *g, uint8_t color);
void gfx_pixel(gfx_t *g, int x, int y, uint8_t color);
void gfx_fill_rect(gfx_t *g, int x, int y, int w, int h, uint8_t color);
void gfx_rect(gfx_t *g, int x, int y, int w, int h, int thickness, uint8_t color);
void gfx_round_rect(gfx_t *g, int x, int y, int w, int h, int r, uint8_t color);
void gfx_icon(gfx_t *g, int x, int y, const tk_icon_t *icon);

// Décode le caractère UTF-8 suivant et avance le pointeur.
uint32_t gfx_utf8_next(const char **ps);
// Texte UTF-8, émojis compris. y = position de la ligne de base. Retourne la largeur dessinée.
int gfx_text(gfx_t *g, const tk_font_t *f, int x, int y, const char *utf8, uint8_t color);
int gfx_text_width(const tk_font_t *f, const char *utf8);
// Texte centré horizontalement dans [x, x+w)
void gfx_text_center(gfx_t *g, const tk_font_t *f, int x, int w, int y, const char *utf8, uint8_t color);
// Paragraphe avec retour à la ligne automatique ; retourne la ligne de base suivante.
int gfx_paragraph(gfx_t *g, const tk_font_t *f, int x, int y, int max_w, int line_gap,
                  const char *utf8, uint8_t color, bool center);

// QR code (texte encodé en octets). Retourne le côté dessiné en pixels, 0 si échec.
int gfx_qr(gfx_t *g, int x, int y, int max_side, const char *text);

// Tourne le tampon natif de 180° sur place.
void gfx_rotate180(uint8_t *fb);
