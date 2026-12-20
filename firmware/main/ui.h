// ui.h — écrans générés sur le cadre et icônes superposées aux photos
#pragma once

#include <stdint.h>
#include "board.h"
#include "gfx.h"
#include "photos.h"
#include "store.h"
#include "weather.h"

// Icônes superposées (bits combinables) ; le niveau batterie est codé sur les bits 8..10
#define OVL_LOW       0x01u
#define OVL_CHARGING  0x02u
#define OVL_OFFLINE   0x04u
#define OVL_LEVEL     0x08u
#define OVL_EMPTY     0x10u
#define OVL_LEVEL_SHIFT 8

uint32_t ui_overlay_flags(const power_status_t *p, const char *battery_icon, int fails);
void ui_draw_overlays(gfx_t *g, uint32_t flags);

// Écran de configuration : illustration + « Ouvrez l'appli à côté du cadre »,
// avec un petit QR code vers app_url (page de téléchargement de l'appli).
void ui_setup_screen(gfx_t *g, const char *app_url);
// Écran d'accueil (aucune photo pour l'instant) : illustration + nom du cadre.
void ui_welcome_screen(gfx_t *g, const tk_settings_t *s, const char *refresh_time);

// Formate l'identifiant "ABCDEFGHJK" en "ABCDE-FGHJK"
void ui_format_id(const char *id, char *out, size_t len);

// Bandeau blanc en bas des photos : message de la photo (et son auteur), date du
// jour, météo du lieu choisi. Tout est facultatif (réglages du cadre).
typedef struct {
    char primary[PH_CAPTION_LEN + 16];   // message « … », ou la date si pas de message
    char secondary[96];                  // prénom · date (sous le message)
    bool is_caption;                     // primary est un message (police manuscrite)
    bool weather;
    int wx_icon, wx_min, wx_max;
} ui_band_t;

// Prépare le contenu ; false s'il n'y a rien à afficher (pas de bandeau).
bool ui_band_prepare(ui_band_t *b, const tk_settings_t *s, const tk_photo_t *p, const tk_weather_t *w,
                     int64_t now_utc);
// Empreinte du contenu (0 = pas de bandeau) : sert à savoir s'il faut redessiner.
uint32_t ui_band_hash(const ui_band_t *b);
void ui_draw_band(gfx_t *g, const ui_band_t *b);
