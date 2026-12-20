// weather.h — prévisions météo du lieu choisi dans l'appli (Open-Meteo, sans clé).
// Récupérées lors de la synchronisation quotidienne et gardées en NVS : le
// carrousel peut ensuite afficher la météo du jour sans WiFi.
#pragma once

#include <stdbool.h>
#include <stdint.h>

#define WX_DAYS 7

typedef struct {
    int64_t fetched_at;        // epoch UTC de la dernière mise à jour (0 = jamais)
    int32_t lat_e4, lon_e4;    // lieu de la prévision (1e-4 degré)
    uint8_t n;
    int32_t ymd[WX_DAYS];      // dates locales du lieu (AAAAMMJJ)
    int8_t code[WX_DAYS];      // code météo WMO
    int8_t tmin[WX_DAYS];      // °C
    int8_t tmax[WX_DAYS];
} tk_weather_t;

void weather_load(tk_weather_t *w);
// Interroge l'API (HTTPS). Retourne true et enregistre si la prévision est à jour.
bool weather_fetch(int32_t lat_e4, int32_t lon_e4, int64_t now, tk_weather_t *w);
// Prévision du jour (AAAAMMJJ) pour ce lieu ; false si inconnue.
bool weather_for_day(const tk_weather_t *w, int32_t lat_e4, int32_t lon_e4, int32_t ymd, int *code, int *tmin,
                     int *tmax);
// Pictogramme (0 soleil, 1 éclaircies, 2 nuages, 3 brouillard, 4 bruine, 5 pluie,
// 6 neige, 7 orage) correspondant à un code WMO.
int weather_icon(int wmo);
