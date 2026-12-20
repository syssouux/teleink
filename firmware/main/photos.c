// photos.c — stockage des photos : LittleFS (flash interne) ou carte microSD (FAT32).
//
// Même organisation sur les deux supports, via les fonctions de fichiers C :
//   <racine>/index.bin        index (en-tête + fiches tk_photo_t), CRC-32
//   <racine>/<c>/<id>.<v>     photo compressée (c = 1re lettre de l'identifiant)
// L'index est écrit dans index.tmp puis renommé : une coupure de courant pendant
// l'écriture laisse l'ancien index (ou le nouveau) intact. Les fichiers que
// l'index ne cite pas (écriture interrompue) sont supprimés par photos_commit(true).

#include "photos.h"

#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifdef TK_HOST
// --- Tests sur PC : dossiers ordinaires, capacité simulée
#define ESP_LOGI(tag, ...) (fprintf(stderr, "I %s: ", tag), fprintf(stderr, __VA_ARGS__), fputc('\n', stderr))
#define ESP_LOGW ESP_LOGI
#define ESP_LOGE ESP_LOGI
#define ph_realloc realloc
static char s_host_flash[256] = "/tmp/tk_flash";
static char s_host_sd[256] = "";
static uint64_t s_host_cap_flash = 26u << 20, s_host_cap_sd = 0;
void photos_host_setup(const char *flash_dir, const char *sd_dir, uint64_t flash_bytes, uint64_t sd_bytes)
{
    snprintf(s_host_flash, sizeof(s_host_flash), "%s", flash_dir);
    snprintf(s_host_sd, sizeof(s_host_sd), "%s", sd_dir ? sd_dir : "");
    s_host_cap_flash = flash_bytes;
    s_host_cap_sd = sd_bytes;
}
#else
#include "board.h"
#include "driver/sdspi_host.h"
#include "esp_heap_caps.h"
#include "esp_littlefs.h"
#include "esp_log.h"
#include "esp_vfs_fat.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "sdmmc_cmd.h"
static void *ph_realloc(void *p, size_t n)
{
    return heap_caps_realloc(p, n, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
}
#define FLASH_BASE "/lfs"
#define SD_BASE "/sd"
static sdmmc_card_t *s_card;
#endif

static const char *TAG = "photos";

#define IDX_MAGIC 0x32504B54u  // "TKP2"
#define IDX_VERSION 1
#define RESERVE_BYTES (1536u * 1024)  // photo du jour + index + métadonnées du système de fichiers

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t entry_size;
    uint32_t count;
    uint32_t crc;
} idx_hdr_t;

typedef struct {
    char root[64];
    bool sd;
    bool ready;
    bool dirty;
    tk_photo_t *e;
    int count, cap;
    int *sorted;
} ph_store_t;

static ph_store_t s_flash, s_sdst;
static ph_store_t *s_act;
static ph_sd_state_t s_sd_state;
#ifndef TK_HOST
static bool s_sd_mounted;
#endif

// ---------------------------------------------------------------------------
// Utilitaires

static void path_of(const ph_store_t *st, const char *id, char v, char *out, size_t len)
{
    snprintf(out, len, "%s/%c/%s.%c", st->root, id[0], id, v);
}

static ph_store_t *s_sort_ctx;
static int cmp_idx(const void *a, const void *b)
{
    const tk_photo_t *x = &s_sort_ctx->e[*(const int *)a];
    const tk_photo_t *y = &s_sort_ctx->e[*(const int *)b];
    if (x->order != y->order) return x->order < y->order ? -1 : 1;
    return strcmp(x->id, y->id);
}

static void st_sort(ph_store_t *st)
{
    for (int i = 0; i < st->count; i++) st->sorted[i] = i;
    s_sort_ctx = st;
    qsort(st->sorted, (size_t)st->count, sizeof(int), cmp_idx);
}

static bool st_reserve(ph_store_t *st, int n)
{
    if (n <= st->cap) return true;
    int cap = st->cap ? st->cap : 64;
    while (cap < n) cap *= 2;
    tk_photo_t *e = ph_realloc(st->e, (size_t)cap * sizeof(tk_photo_t));
    if (!e) return false;
    st->e = e;
    int *s = ph_realloc(st->sorted, (size_t)cap * sizeof(int));
    if (!s) return false;
    st->sorted = s;
    st->cap = cap;
    return true;
}

static int st_index(const ph_store_t *st, const char *id, char v)
{
    for (int i = 0; i < st->count; i++) {
        if (st->e[i].variant == v && strcmp(st->e[i].id, id) == 0) return i;
    }
    return -1;
}

static void st_remove_at(ph_store_t *st, int i, bool unlink_file)
{
    if (unlink_file) {
        char p[96];
        path_of(st, st->e[i].id, st->e[i].variant, p, sizeof(p));
        unlink(p);
    }
    st->e[i] = st->e[st->count - 1];
    st->count--;
    st->dirty = true;
}

static bool replace_file(const char *tmp, const char *dst)
{
    if (rename(tmp, dst) == 0) return true;  // LittleFS : remplacement atomique
    unlink(dst);                              // FAT : la cible doit d'abord disparaître
    return rename(tmp, dst) == 0;
}

static void sanitize(tk_photo_t *p)
{
    p->id[12] = 0;
    p->caption[PH_CAPTION_LEN - 1] = 0;
    p->sender[PH_SENDER_LEN - 1] = 0;
}

// ---------------------------------------------------------------------------
// Index

static bool st_load_file(ph_store_t *st, const char *name)
{
    char p[96];
    snprintf(p, sizeof(p), "%s/%s", st->root, name);
    FILE *f = fopen(p, "rb");
    if (!f) return false;
    idx_hdr_t h;
    bool ok = fread(&h, sizeof(h), 1, f) == 1 && h.magic == IDX_MAGIC && h.version == IDX_VERSION &&
              h.entry_size == sizeof(tk_photo_t) && h.count <= 100000 && st_reserve(st, (int)h.count);
    if (ok && h.count) {
        ok = fread(st->e, sizeof(tk_photo_t), h.count, f) == h.count &&
             tk_crc32((const uint8_t *)st->e, (size_t)h.count * sizeof(tk_photo_t)) == h.crc;
    }
    fclose(f);
    if (!ok) return false;
    st->count = (int)h.count;
    for (int i = 0; i < st->count; i++) sanitize(&st->e[i]);
    return true;
}

static void st_load(ph_store_t *st)
{
    st->count = 0;
    if (!st_load_file(st, "index.bin") && !st_load_file(st, "index.tmp")) {
        st->count = 0;
    }
    st_sort(st);
    st->dirty = false;
    st->ready = true;
}

static bool st_save(ph_store_t *st)
{
    if (!st->ready) return false;
    char tmp[96], dst[96];
    snprintf(tmp, sizeof(tmp), "%s/index.tmp", st->root);
    snprintf(dst, sizeof(dst), "%s/index.bin", st->root);
    FILE *f = fopen(tmp, "wb");
    if (!f) {
        ESP_LOGE(TAG, "écriture de l'index impossible (%s)", st->root);
        return false;
    }
    idx_hdr_t h = {
        .magic = IDX_MAGIC,
        .version = IDX_VERSION,
        .entry_size = sizeof(tk_photo_t),
        .count = (uint32_t)st->count,
        .crc = tk_crc32((const uint8_t *)st->e, (size_t)st->count * sizeof(tk_photo_t)),
    };
    bool ok = fwrite(&h, sizeof(h), 1, f) == 1 &&
              (st->count == 0 || fwrite(st->e, sizeof(tk_photo_t), (size_t)st->count, f) == (size_t)st->count);
    ok = fflush(f) == 0 && ok;
    fsync(fileno(f));
    ok = fclose(f) == 0 && ok;
    if (!ok || !replace_file(tmp, dst)) {
        ESP_LOGE(TAG, "index incomplet (%s)", st->root);
        return false;
    }
    st->dirty = false;
    st_sort(st);
    return true;
}

// Supprime les fichiers que l'index ne connaît pas (écritures interrompues).
static void st_gc(ph_store_t *st)
{
    DIR *top = opendir(st->root);
    if (!top) return;
    struct dirent *d;
    char sub[96], p[160];
    int removed = 0;
    while ((d = readdir(top)) != NULL) {
        // sous-dossiers d'une lettre ou d'un chiffre (jamais « . » : ce serait la racine)
        char c0 = d->d_name[0];
        if (strlen(d->d_name) != 1 || !((c0 >= '0' && c0 <= '9') || (c0 >= 'A' && c0 <= 'Z'))) continue;
        snprintf(sub, sizeof(sub), "%.63s/%.1s", st->root, d->d_name);
        DIR *dd = opendir(sub);
        if (!dd) continue;
        struct dirent *f;
        while ((f = readdir(dd)) != NULL) {
            const char *n = f->d_name;
            if (n[0] == '.') continue;
            bool known = false;
            if (strlen(n) == 14 && n[12] == '.') {
                char id[13];
                memcpy(id, n, 12);
                id[12] = 0;
                known = st_index(st, id, n[13]) >= 0;
            }
            if (!known) {
                snprintf(p, sizeof(p), "%.95s/%.60s", sub, n);
                if (unlink(p) == 0) removed++;
            }
        }
        closedir(dd);
    }
    closedir(top);
    if (removed) ESP_LOGI(TAG, "%d fichier(s) orphelin(s) supprimé(s)", removed);
}

// ---------------------------------------------------------------------------
// Supports

#ifndef TK_HOST
static void sd_unmount(void)
{
    if (s_sd_mounted) {
        esp_vfs_fat_sdcard_unmount(SD_BASE, s_card);
        s_card = NULL;
        s_sd_mounted = false;
    }
    board_sd_power(false);
}

static ph_sd_state_t sd_mount(bool format)
{
    if (s_sd_mounted) return PH_SD_OK;
    if (board_spi_bus() != ESP_OK) return PH_SD_NONE;
    board_sd_power(true);
    vTaskDelay(pdMS_TO_TICKS(40));  // mise sous tension de la carte

    sdmmc_host_t host = SDSPI_HOST_DEFAULT();
    host.slot = BOARD_SPI_HOST;
    sdspi_device_config_t slot = SDSPI_DEVICE_CONFIG_DEFAULT();
    slot.host_id = BOARD_SPI_HOST;
    slot.gpio_cs = PIN_SD_CS;
    esp_vfs_fat_mount_config_t mc = {
        .format_if_mount_failed = format,
        .max_files = 4,
        .allocation_unit_size = 32 * 1024,
    };
    esp_err_t err = esp_vfs_fat_sdspi_mount(SD_BASE, &host, &slot, &mc, &s_card);
    if (err == ESP_OK && format) {
        // La carte était déjà lisible : formatage explicite (demandé depuis l'appli)
        ESP_LOGW(TAG, "formatage de la carte SD");
        err = esp_vfs_fat_sdcard_format_cfg(SD_BASE, s_card, &mc);
    }
    if (err != ESP_OK) {
        // ESP_FAIL : carte présente mais système de fichiers inconnu (exFAT…)
        ph_sd_state_t st = err == ESP_FAIL ? PH_SD_UNREADABLE : PH_SD_NONE;
        if (s_card) {
            esp_vfs_fat_sdcard_unmount(SD_BASE, s_card);
            s_card = NULL;
        }
        board_sd_power(false);
        if (st == PH_SD_UNREADABLE) ESP_LOGW(TAG, "carte SD illisible (formatez-la en FAT32)");
        return st;
    }
    s_sd_mounted = true;
    return PH_SD_OK;
}
#endif

static bool ensure_active(void)
{
    if (!s_act) return false;
#ifndef TK_HOST
    if (s_act->sd && !s_sd_mounted) {
        if (sd_mount(false) != PH_SD_OK) {
            ESP_LOGW(TAG, "carte SD retirée : retour à la flash interne");
            s_sd_state = PH_SD_NONE;
            s_act = &s_flash;
        }
    }
#endif
    return s_act->ready;
}

static void st_open(ph_store_t *st, const char *root, bool sd)
{
    snprintf(st->root, sizeof(st->root), "%s", root);
    st->sd = sd;
    mkdir(st->root, 0775);
    st_load(st);
}

void photos_init(bool try_sd, bool sd_known_ok, bool format_sd)
{
    s_act = NULL;
#ifdef TK_HOST
    (void)format_sd;
    st_open(&s_flash, s_host_flash, false);
    s_act = &s_flash;
    s_sd_state = PH_SD_NONE;
    if ((try_sd || sd_known_ok) && s_host_sd[0]) {
        st_open(&s_sdst, s_host_sd, true);
        s_sd_state = PH_SD_OK;
        s_act = &s_sdst;
    }
#else
    esp_vfs_littlefs_conf_t conf = {
        .base_path = FLASH_BASE,
        .partition_label = "photos",
        .format_if_mount_failed = true,
    };
    esp_err_t err = esp_vfs_littlefs_register(&conf);
    if (err == ESP_OK || err == ESP_ERR_INVALID_STATE) {
        st_open(&s_flash, FLASH_BASE "/ph", false);
        s_act = &s_flash;
    } else {
        ESP_LOGE(TAG, "flash des photos inutilisable : %s", esp_err_to_name(err));
    }
    s_sd_state = PH_SD_NONE;
    if (try_sd || sd_known_ok || format_sd) {
        s_sd_state = sd_mount(format_sd);
        if (s_sd_state == PH_SD_OK) {
            st_open(&s_sdst, SD_BASE "/teleink", true);
            s_act = &s_sdst;
        }
    }
#endif
    ESP_LOGI(TAG, "%d photo(s) sur %s", s_act ? s_act->count : 0,
             s_act && s_act->sd ? "la carte SD" : "la flash interne");
}

void photos_release_bus(void)
{
#ifndef TK_HOST
    if (s_sd_mounted) {
        photos_commit(false);
        sd_unmount();
    }
#endif
}

ph_sd_state_t photos_sd_state(void)
{
    return s_sd_state;
}

void photos_info(ph_info_t *out)
{
    memset(out, 0, sizeof(*out));
    out->sd = s_sd_state;
    out->on_sd = s_act && s_act->sd;
    if (!ensure_active()) return;
#ifdef TK_HOST
    out->total = s_act->sd ? s_host_cap_sd : s_host_cap_flash;
    for (int i = 0; i < s_act->count; i++) out->used += photos_footprint(s_act->e[i].zsize);
#else
    if (s_act->sd) {
        uint64_t total = 0, free_b = 0;
        if (esp_vfs_fat_info(SD_BASE, &total, &free_b) == ESP_OK) {
            out->total = total;
            out->used = total - free_b;
        }
    } else {
        size_t total = 0, used = 0;
        if (esp_littlefs_info("photos", &total, &used) == ESP_OK) {
            out->total = total;
            out->used = used;
        }
    }
#endif
}

uint64_t photos_footprint(uint32_t zsize)
{
    // LittleFS : blocs de 4 Ko + métadonnées ; FAT : grappes de 32 Ko au plus
    uint32_t unit = (s_act && s_act->sd) ? 32768u : 4096u;
    return ((uint64_t)zsize + unit - 1) / unit * unit + 4096u;
}

uint64_t photos_capacity(void)
{
    ph_info_t in;
    photos_info(&in);
    if (!s_act || in.total == 0) return 0;
    // Place libre + place déjà prise par nos photos (elles peuvent être remplacées)
    uint64_t ours = 0;
    for (int i = 0; i < s_act->count; i++) ours += photos_footprint(s_act->e[i].zsize);
    uint64_t free_b = in.total > in.used ? in.total - in.used : 0;
    uint64_t cap = free_b + ours;
    return cap > RESERVE_BYTES ? cap - RESERVE_BYTES : 0;
}

// ---------------------------------------------------------------------------
// Photos

int photos_count(void)
{
    return s_act ? s_act->count : 0;
}

const tk_photo_t *photos_get(int i)
{
    if (!s_act || i < 0 || i >= s_act->count) return NULL;
    return &s_act->e[s_act->sorted[i]];
}

const tk_photo_t *photos_find(const char *id, char variant)
{
    if (!s_act) return NULL;
    int i = st_index(s_act, id, variant);
    return i >= 0 ? &s_act->e[i] : NULL;
}

static esp_err_t st_put(ph_store_t *st, const tk_photo_t *meta, const uint8_t *z)
{
    if (!meta || meta->zsize == 0 || meta->zsize > PH_ZMAX || strlen(meta->id) != 12) {
        return ESP_ERR_INVALID_SIZE;
    }
    char dir[80], p[96], tmp[100];
    snprintf(dir, sizeof(dir), "%s/%c", st->root, meta->id[0]);
    mkdir(dir, 0775);
    path_of(st, meta->id, meta->variant, p, sizeof(p));
    snprintf(tmp, sizeof(tmp), "%s.tmp", p);
    FILE *f = fopen(tmp, "wb");
    if (!f) return ESP_FAIL;
    bool ok = fwrite(z, 1, meta->zsize, f) == meta->zsize;
    ok = fflush(f) == 0 && ok;
    ok = fclose(f) == 0 && ok;
    if (!ok || !replace_file(tmp, p)) {
        int e = errno;
        unlink(tmp);
        return e == ENOSPC ? ESP_ERR_NO_MEM : ESP_FAIL;
    }
    int i = st_index(st, meta->id, meta->variant);
    if (i < 0) {
        if (!st_reserve(st, st->count + 1)) return ESP_ERR_NO_MEM;
        i = st->count++;
    }
    st->e[i] = *meta;
    sanitize(&st->e[i]);
    st->dirty = true;
    return st_save(st) ? ESP_OK : ESP_FAIL;
}

esp_err_t photos_put(const tk_photo_t *meta, const uint8_t *z)
{
    if (!ensure_active()) return ESP_ERR_INVALID_STATE;
    return st_put(s_act, meta, z);
}

void photos_set_order(const char *id, char variant, uint32_t order)
{
    if (!s_act) return;
    int i = st_index(s_act, id, variant);
    if (i >= 0 && s_act->e[i].order != order) {
        s_act->e[i].order = order;
        s_act->dirty = true;
    }
}

bool photos_set_text(const char *id, char variant, const char *caption, const char *sender)
{
    if (!s_act) return false;
    int i = st_index(s_act, id, variant);
    if (i < 0) return false;
    tk_photo_t *e = &s_act->e[i];
    if (strncmp(e->caption, caption, sizeof(e->caption) - 1) == 0 &&
        strncmp(e->sender, sender, sizeof(e->sender) - 1) == 0) {
        return false;
    }
    size_t lc = strnlen(caption, sizeof(e->caption) - 1);
    memcpy(e->caption, caption, lc);
    e->caption[lc] = 0;
    size_t ls = strnlen(sender, sizeof(e->sender) - 1);
    memcpy(e->sender, sender, ls);
    e->sender[ls] = 0;
    s_act->dirty = true;
    return true;
}

int photos_retain(const char (*ids)[13], int n, char variant, const char *pin_id, char pin_variant)
{
    if (!ensure_active()) return 0;
    ph_store_t *st = s_act;
    int removed = 0;
    for (int i = st->count - 1; i >= 0; i--) {
        const tk_photo_t *e = &st->e[i];
        bool keep = pin_id && e->variant == pin_variant && strcmp(e->id, pin_id) == 0;
        for (int k = 0; !keep && k < n; k++) {
            keep = e->variant == variant && strcmp(e->id, ids[k]) == 0;
        }
        if (!keep) {
            st_remove_at(st, i, true);
            removed++;
        }
    }
    if (removed) st_save(st);
    return removed;
}

static bool st_read(ph_store_t *st, const tk_photo_t *p, uint8_t *zbuf)
{
    char path[96];
    path_of(st, p->id, p->variant, path, sizeof(path));
    FILE *f = fopen(path, "rb");
    bool ok = false;
    if (f) {
        ok = fread(zbuf, 1, p->zsize, f) == p->zsize && tk_crc32(zbuf, p->zsize) == p->crc;
        fclose(f);
    }
    return ok;
}

bool photos_read(const tk_photo_t *p, uint8_t *zbuf)
{
    if (!p || !ensure_active()) return false;
    if (st_read(s_act, p, zbuf)) return true;
    ESP_LOGW(TAG, "photo %s illisible : retirée de la mémoire", p->id);
    int i = st_index(s_act, p->id, p->variant);
    if (i >= 0) {
        st_remove_at(s_act, i, true);
        st_save(s_act);
    }
    return false;
}

bool photos_copy_from_flash(const char *id, char variant, uint32_t crc, uint8_t *zbuf)
{
    if (!s_act || !s_act->sd || !s_flash.ready) return false;
    int i = st_index(&s_flash, id, variant);
    if (i < 0 || s_flash.e[i].crc != crc) return false;
    tk_photo_t meta = s_flash.e[i];
    if (!st_read(&s_flash, &meta, zbuf) || !ensure_active() || !s_act->sd) return false;
    return st_put(s_act, &meta, zbuf) == ESP_OK;
}

void photos_wipe(void)
{
#ifdef TK_HOST
    ph_store_t *stores[] = {&s_flash, &s_sdst};
    for (int k = 0; k < 2; k++) {
        if (!stores[k]->ready) continue;
        stores[k]->count = 0;
        st_save(stores[k]);
        st_gc(stores[k]);
    }
#else
    if (s_sd_mounted) sd_unmount();
    esp_vfs_littlefs_unregister("photos");
    esp_err_t err = esp_littlefs_format("photos");
    ESP_LOGW(TAG, "flash des photos effacée (%s)", esp_err_to_name(err));
    if (sd_mount(false) == PH_SD_OK) {
        // index vide puis nettoyage : tous les fichiers du dossier disparaissent
        st_open(&s_sdst, SD_BASE "/teleink", true);
        s_sdst.count = 0;
        st_save(&s_sdst);
        st_gc(&s_sdst);
        unlink(SD_BASE "/teleink/index.bin");
        unlink(SD_BASE "/teleink/index.tmp");
        ESP_LOGW(TAG, "photos de la carte SD effacées");
        sd_unmount();
    }
#endif
    s_act = NULL;
}

void photos_commit(bool gc)
{
    if (!s_act || !s_act->ready) return;
    if (s_act->dirty) st_save(s_act);
    if (gc && ensure_active()) st_gc(s_act);
}
