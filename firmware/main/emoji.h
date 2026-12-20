// emoji.h — émojis dans les textes du cadre (messages des photos, nom du cadre).
// Dessins Twemoji (CC BY 4.0) convertis pour les 6 encres par tools/gen_emoji.py,
// embarqués dans le firmware (main/emoji.bin, ≈ 430 Ko, ~1 950 émojis).
#pragma once

#include <stdbool.h>
#include <stdint.h>
#include "gfx.h"

// Reconnaît la plus longue séquence d'émoji au début de s (UTF-8).
// Retourne son numéro (>= 0) et les octets consommés, ou -1.
int emoji_match(const char *s, int *bytes);
// Dessine l'émoji n dans un carré de côté size, coin haut gauche (x, y).
void emoji_draw(gfx_t *g, int n, int x, int y, int size);
// Caractère sans dessin propre dans une séquence d'émoji : sélecteur de
// variante, liant (ZWJ), teinte de peau (rendue avec l'émoji de base), étiquettes.
bool emoji_ignorable(uint32_t cp);
