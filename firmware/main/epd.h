// epd.h — pilote du panneau 13,3" E Ink Spectra 6 (contrôleur double puce T133A01)
#pragma once

#include <stdint.h>
#include "esp_err.h"

// Codes couleur natifs du panneau (4 bits par pixel)
enum {
    EPD_BLACK = 0x0,
    EPD_WHITE = 0x1,
    EPD_YELLOW = 0x2,
    EPD_RED = 0x3,
    EPD_BLUE = 0x5,
    EPD_GREEN = 0x6,
};

// Alimente le panneau, l'initialise et affiche le tampon (EPD_BUF_SIZE octets,
// 1200 px par ligne, 2 pixels par octet, pixel de gauche dans le quartet haut).
// Bloque pendant le rafraîchissement (~30 à 40 s), puis coupe l'alimentation.
esp_err_t epd_show(const uint8_t *framebuffer);
