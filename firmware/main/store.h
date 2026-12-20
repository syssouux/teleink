// store.h — paramètres persistants (NVS). Les photos sont dans photos.h.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "esp_err.h"

#define TK_ID_LEN 10  // identifiant du cadre : 10 caractères base32 Crockford

typedef struct {
    // Identité (générée au premier démarrage, conservée même après reset WiFi)
    char id[TK_ID_LEN + 1];
    char key[33];          // secret de l'appareil (128 bits en hexadécimal)
    // Connexion
    char ssid[33];
    char pass[65];
    char server[129];      // URL de base, ex. https://exemple.fr/teleink
    bool registered;       // enregistré avec succès sur le serveur
    // Ce qui est à l'écran
    char shown_key[48];    // "<photo>:<p|l>", "welcome:…" ou "setup"
    uint32_t shown_flags;  // icônes superposées au moment de l'affichage
    int shown_rot;         // orientation au moment de l'affichage
    // Réglages transmis par le serveur
    char name[49];         // nom du cadre (écran d'accueil)
    int rotation;          // 0/90/180/270
    char battery_icon[8];  // "low" | "always" | "never"
    char refresh_time[8];  // "HH:MM" (heure locale du cadre, pour l'écran d'accueil)
    // Carrousel (géré par le cadre, sans WiFi)
    bool car_enabled;
    bool car_random;
    int32_t car_every;     // minutes entre deux photos
    int64_t car_last;      // dernier changement de photo (epoch UTC)
    int64_t car_hold;      // pas de changement avant (photo du jour affichée)
    // Bandeau blanc en bas de l'écran (date, météo, message de la photo)
    bool show_date;
    bool show_caption;
    bool wx_enabled;
    int32_t wx_lat_e4;     // lieu de la météo (1e-4 degré)
    int32_t wx_lon_e4;
    uint32_t shown_band;   // empreinte du bandeau affiché (0 = pas de bandeau)
    // Fuseau horaire du cadre (pour la date locale) : décalage actuel et prochain changement
    int32_t tz_offset;     // secondes
    int64_t tz_next;       // epoch UTC du prochain changement d'heure (0 = aucun)
    int32_t tz_next_offset;
    // Carte microSD
    int8_t sd_state;       // dernier état connu (ph_sd_state_t)
    int64_t sd_format_done; // dernière demande de formatage traitée (horodatage serveur)
} tk_settings_t;

esp_err_t store_init(void);
void store_load(tk_settings_t *s);
// Crée l'identifiant et le secret s'ils n'existent pas encore. À appeler une fois la
// radio active : le générateur matériel produit alors un aléa véritable.
void store_ensure_identity(tk_settings_t *s);
bool store_has_identity(const tk_settings_t *s);
void store_save(const tk_settings_t *s);
bool store_provisioned(const tk_settings_t *s);
// Efface tous les réglages, le WiFi et l'identité du cadre (remise à zéro).
void store_erase(void);
// Décalage horaire local (secondes) à l'instant donné.
int32_t store_tz_offset(const tk_settings_t *s, int64_t now);
