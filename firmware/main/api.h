// api.h — protocole entre le cadre et le serveur PHP (voir docs/PROTOCOLE.md)
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "board.h"
#include "photos.h"
#include "store.h"

#define CAR_MAX 5000  // photos du carrousel acceptées (liste en PSRAM)

typedef struct {
    const char *reason;     // "boot" | "timer" | "button"
    power_status_t power;
    int rssi;
    uint32_t shown_flags;
    int fails;              // échecs consécutifs avant ce cycle
    ph_info_t storage;      // support des photos (flash interne ou carte SD)
    int photo_count;
    int64_t sd_format_done; // dernière demande de formatage traitée
} sync_req_t;

typedef struct {
    char id[13];
    uint32_t crc;           // CRC-32 du fichier compressé
    int zsize;
    char caption[PH_CAPTION_LEN];
    char sender[PH_SENDER_LEN];
} car_item_t;

typedef struct {
    int64_t now;            // heure serveur (UTC)
    int64_t next_daily_s;   // secondes avant la prochaine synchronisation quotidienne
    // Ce que le cadre doit afficher
    char show_type[12];     // "image" (photo de la pile) | "pick" (photo du carrousel demandée
                            // dans l'appli) | "carousel" | "welcome" | "keep"
    char show_id[13];
    char show_key[48];
    uint32_t show_crc;
    int show_zsize;
    char show_caption[PH_CAPTION_LEN];
    char show_sender[PH_SENDER_LEN];
    bool show_advance;      // carrousel : changer de photo tout de suite
    char variant;           // 'p' | 'l' : version des photos adaptée à l'orientation
    // Carrousel
    bool car_enabled;
    bool car_random;
    int car_every;          // minutes (6 h au moins)
    int car_count;
    car_item_t *car;        // en PSRAM, libéré par api_sync_free()
    // Réglages du cadre
    int rotation;
    char name[49];
    char battery_icon[8];
    char refresh_time[8];
    // Bandeau du bas
    bool band_date;
    bool band_caption;
    bool wx_enabled;
    int32_t wx_lat_e4, wx_lon_e4;
    // Fuseau horaire du cadre
    int32_t tz_offset;
    int64_t tz_next;
    int32_t tz_next_offset;
    // Carte SD : formatage demandé depuis l'appli (horodatage, 0 = aucun)
    int64_t sd_format;
    // Mise à jour du firmware proposée
    bool ota;
    int ota_code;
    char ota_url[256];
} sync_resp_t;

typedef enum {
    API_OK = 0,
    API_ERR_NET,      // serveur injoignable
    API_ERR_AUTH,     // identifiant/clé refusés
    API_ERR_PROTO,    // réponse inattendue
} api_result_t;

// owner : clé de l'appli qui configure le cadre (elle en devient propriétaire), ou NULL
api_result_t api_register(const tk_settings_t *s, const char *owner, char *err_msg, size_t err_len);
api_result_t api_sync(const tk_settings_t *s, const sync_req_t *req, sync_resp_t *resp);
void api_sync_free(sync_resp_t *resp);
api_result_t api_ack(const tk_settings_t *s, const char *image_id, const char *key);
// Remise à zéro : le serveur efface ce cadre, ses photos et ses propriétaires.
api_result_t api_reset(const tk_settings_t *s);
// Télécharge une photo compressée (zsize octets) dans buf et vérifie son CRC.
api_result_t api_download(const tk_settings_t *s, const char *image_id, char variant, uint8_t *buf, int zsize,
                          uint32_t crc);
