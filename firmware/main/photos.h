// photos.h — photos gardées par le cadre (carrousel + photo du jour).
//
// Deux supports possibles, avec le même format de fichiers :
//   - la flash interne (partition « photos », LittleFS, ≈ 26 Mo, ~90 photos) ;
//   - une carte microSD (FAT32) si elle est insérée : elle prend alors le relais
//     (des milliers de photos), la flash interne reste en secours.
// Chaque photo est un fichier <racine>/<1re lettre>/<id>.<p|l> (deflate brut) ;
// un index (ordre, CRC, légende…) est réécrit de façon atomique dans index.bin.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "esp_err.h"

#define PH_CAPTION_LEN 192          // message de la photo, UTF-8 (80 caractères, émojis compris)
#define PH_SENDER_LEN 41            // prénom de l'expéditeur
#define PH_ZMAX (1024 * 1024)       // taille maximale d'une photo compressée

typedef struct {
    char id[13];
    char variant;                   // 'p' (cadre en portrait) ou 'l' (paysage)
    uint8_t reserved[2];
    uint32_t order;                 // position dans le carrousel (ordre du serveur)
    uint32_t crc;                   // CRC-32 des données compressées
    uint32_t zsize;                 // taille compressée
    char caption[PH_CAPTION_LEN];
    char sender[PH_SENDER_LEN];
} tk_photo_t;

typedef enum {
    PH_SD_NONE = 0,                 // pas de carte (ou pas cherchée)
    PH_SD_OK = 1,                   // carte utilisée
    PH_SD_UNREADABLE = 2,           // carte présente mais illisible (pas en FAT32)
} ph_sd_state_t;

typedef struct {
    bool on_sd;                     // le support actif est la carte SD
    ph_sd_state_t sd;
    uint64_t total;                 // octets du support actif
    uint64_t used;
} ph_info_t;

// Monte la flash interne et, si try_sd, la carte SD (format_sd : la formater
// en FAT32 avant usage — demandé depuis l'appli). Sans try_sd, la carte n'est
// utilisée que si sd_known_ok (dernier état connu, pour éviter de la chercher à
// chaque réveil du carrousel).
void photos_init(bool try_sd, bool sd_known_ok, bool format_sd);
// Libère le bus SPI et coupe la carte SD (avant l'affichage) ; elle est
// remontée automatiquement si on relit une photo ensuite.
void photos_release_bus(void);
void photos_info(ph_info_t *out);
ph_sd_state_t photos_sd_state(void);

int photos_count(void);
const tk_photo_t *photos_get(int i);                 // dans l'ordre du carrousel
const tk_photo_t *photos_find(const char *id, char variant);
// Ajoute ou remplace une photo (meta->zsize octets de z), index mis à jour.
esp_err_t photos_put(const tk_photo_t *meta, const uint8_t *z);
void photos_set_order(const char *id, char variant, uint32_t order);
// Met à jour le message et le prénom d'une photo (légende modifiée dans l'appli).
// Retourne true si quelque chose a changé.
bool photos_set_text(const char *id, char variant, const char *caption, const char *sender);
// Ne garde que les photos listées (dans la version donnée) et la photo épinglée.
int photos_retain(const char (*ids)[13], int n, char variant, const char *pin_id, char pin_variant);
// Lit une photo compressée (vérifie le CRC). zbuf doit faire au moins p->zsize octets.
bool photos_read(const tk_photo_t *p, uint8_t *zbuf);
// Copie depuis la flash interne une photo absente de la carte SD (évite de la
// retélécharger quand une carte vient d'être insérée).
bool photos_copy_from_flash(const char *id, char variant, uint32_t crc, uint8_t *zbuf);
// Remise à zéro : efface toutes les photos (flash interne reformatée ; sur la
// carte SD, seul le dossier teleink/ est vidé, le reste de la carte n'est pas touché).
void photos_wipe(void);
// Écrit l'index s'il a changé, et supprime les fichiers orphelins (gc).
void photos_commit(bool gc);
// Place totale utilisable pour les photos sur le support actif (marge pour la
// photo du jour et l'index déduite), et place occupée par une photo de zsize octets.
uint64_t photos_capacity(void);
uint64_t photos_footprint(uint32_t zsize);

uint32_t tk_crc32(const uint8_t *data, size_t len);
// Décompresse un flux deflate brut ; true si exactement cap octets ont été produits.
bool tk_inflate(const uint8_t *src, size_t n, uint8_t *dst, size_t cap);
