// main.c — TeleInk : cadre photo e-paper pour Seeed reTerminal E1004
//
// Cycle de vie :
//   - Premier démarrage, ou bouton maintenu 5 s : configuration Bluetooth
//     (l'appli envoie le WiFi ; le téléphone devient propriétaire du cadre).
//   - Boutons du devant : ← / → photo précédente / suivante du carrousel, sans
//     WiFi ; « rafraîchir » : synchronisation tout de suite.
//   - Une synchronisation WiFi par jour à l'heure choisie (ou sur appui du
//     bouton « rafraîchir ») : réglages, photo du jour (la « pile »), photo
//     demandée dans l'appli (« Afficher sur le cadre »), mise à jour du carrousel
//     gardé en mémoire (flash interne, ou carte microSD si elle est insérée),
//     prévisions météo, puis sommeil profond.
//   - Entre deux synchronisations, le cadre fait tourner lui-même le carrousel
//     au rythme choisi (6 h au moins), sans allumer le WiFi.
//   - Un bandeau blanc en bas des photos peut afficher le message de la photo,
//     la date et la météo du jour (réglages du cadre dans l'appli).
//   - WiFi ou serveur injoignable : petite icône « WiFi barré », le carrousel
//     continue ; un nouvel essai 1 h plus tard, puis à chaque créneau quotidien.
//   Des réveils courts sans WiFi corrigent aussi la dérive de l'horloge (RTC
//   PCF8563) et mettent à jour l'icône de charge.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "api.h"
#include "ble_prov.h"
#include "board.h"
#include "cJSON.h"
#include "epd.h"
#include "esp_heap_caps.h"
#include "esp_idf_version.h"
#include "esp_log.h"
#include "esp_random.h"
#include "esp_sleep.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "gfx.h"
#include "net.h"
#include "ota.h"
#include "photos.h"
#include "sdkconfig.h"
#include "store.h"
#include "server_url.h"
#include "ui.h"
#include "version.h"
#include "weather.h"

static const char *TAG = "teleink";

#define SETUP_TIMEOUT_MS (15 * 60 * 1000)
#define HOLD_FOR_SETUP_MS 5000
#define HOLD_FOR_RESET_MS 10000
#define MAX_SLEEP_PLUGGED_S 1800   // sur secteur : on vérifie la charge toutes les 30 min
#define DUE_TOL 300                // un réveil jusqu'à 5 min en avance compte comme à l'heure
#define RETRY_S 3600               // nouvel essai WiFi 1 h après un échec
#define DOWNLOAD_BUDGET_US (150LL * 1000000)          // temps max passé à remplir le carrousel
#define DOWNLOAD_BUDGET_PLUGGED_US (900LL * 1000000)  // sur secteur : on peut prendre son temps
#define WX_MAX_AGE_S (3 * 3600)                       // prévisions rafraîchies au plus toutes les 3 h
#define ZBUF_SIZE PH_ZMAX
#define HIST_N 24                                     // photos gardées dans l'historique

// État conservé pendant le sommeil profond (perdu si la batterie est débranchée)
typedef struct {
    uint32_t magic;
    int64_t target;      // prochain réveil prévu (epoch UTC), 0 = inconnu
    int64_t next_daily;  // prochaine synchronisation quotidienne (epoch UTC), 0 = inconnue
    int64_t retry_at;    // nouvel essai après un échec (epoch UTC), 0 = aucun
    int32_t fails;       // synchronisations ratées consécutives (WiFi ou serveur)
    // Photos affichées récemment (mode « au hasard » : le bouton ← revient
    // vraiment à la photo d'avant, → repart vers les suivantes déjà vues)
    int8_t hist_len;
    int8_t hist_pos;     // position de la photo à l'écran dans hist
    char hist[HIST_N][13];
} rtc_state_t;

#define RTC_MAGIC 0x544B5256u
RTC_DATA_ATTR static rtc_state_t s_rtc;

static tk_settings_t S;
static tk_weather_t s_wx;
static uint8_t *s_fb;
static uint8_t *s_zbuf;
static sync_resp_t s_resp;  // hors de la pile (la liste du carrousel est en PSRAM)
static bool s_photos_ready;
static int s_hist_target = -1;  // affichage en cours = retour dans l'historique (position visée)

__attribute__((noreturn)) static void deep_sleep(int64_t seconds);

// ---------------------------------------------------------------------------
// Mémoire

static uint8_t *psram_buf(uint8_t **slot, size_t len)
{
    if (!*slot) {
        *slot = heap_caps_malloc(len, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
        if (!*slot) {
            ESP_LOGE(TAG, "mémoire PSRAM insuffisante");
            deep_sleep(3600);
        }
    }
    return *slot;
}

static uint8_t *framebuffer(void)
{
    return psram_buf(&s_fb, EPD_BUF_SIZE);
}

static uint8_t *zbuffer(void)
{
    return psram_buf(&s_zbuf, ZBUF_SIZE);
}

// ---------------------------------------------------------------------------
// Sommeil

static void wait_keys_released(void)
{
    // Un bouton encore enfoncé réveillerait immédiatement le cadre.
    int64_t t0 = esp_timer_get_time();
    while (board_any_key_down() && esp_timer_get_time() - t0 < 15000000) {
        vTaskDelay(pdMS_TO_TICKS(50));
    }
}

// Index des photos écrit et carte SD coupée avant tout sommeil
static void storage_close(void)
{
    if (s_photos_ready) {
        photos_commit(false);
        photos_release_bus();
    }
}

__attribute__((noreturn)) static void deep_sleep(int64_t seconds)
{
    storage_close();
    board_deep_sleep(seconds);
}

// Monte le stockage des photos. try_sd : chercher une carte SD (réveils avec WiFi) ;
// sinon la carte n'est utilisée que si elle l'était la dernière fois.
static void storage_open(bool try_sd, bool format_sd)
{
    if (s_photos_ready && !format_sd) {
        return;
    }
    if (s_photos_ready) {
        photos_release_bus();
    }
    photos_init(try_sd, S.sd_state == PH_SD_OK, format_sd);
    s_photos_ready = true;
    int8_t st = (int8_t)photos_sd_state();
    if ((try_sd || format_sd || S.sd_state == PH_SD_OK) && st != S.sd_state) {
        S.sd_state = st;
        store_save(&S);
    }
}

__attribute__((noreturn)) static void sleep_until(int64_t target, bool plugged)
{
    storage_close();
    wait_keys_released();
    int64_t now = 0;
    int64_t remaining = 6 * 3600;
    if (target > 0 && board_rtc_get(&now)) {
        remaining = target - now;
    }
    if (remaining < 10) {
        remaining = 10;
    }
    int64_t sleep_s = remaining;
    if (remaining > 1800) {
        // On se réveille un peu en avance (dérive de l'oscillateur interne),
        // l'horloge RTC permet ensuite de dormir exactement le temps restant.
        int64_t margin = remaining * 3 / 100;
        if (margin < 60) margin = 60;
        sleep_s = remaining - margin;
    }
    if (plugged && sleep_s > MAX_SLEEP_PLUGGED_S) {
        sleep_s = MAX_SLEEP_PLUGGED_S;
    }
    board_deep_sleep(sleep_s);
}

static void error_beep(void)
{
    board_beep(900, 120);
    vTaskDelay(pdMS_TO_TICKS(120));
    board_beep(700, 200);
}

// ---------------------------------------------------------------------------
// Carrousel et affichage (sans réseau)

static char variant_for(int rotation)
{
    return (rotation == 90 || rotation == 270) ? 'l' : 'p';
}

static int count_variant(char v)
{
    int n = 0;
    for (int i = 0; i < photos_count(); i++) {
        if (photos_get(i)->variant == v) n++;
    }
    return n;
}

// k-ième photo (dans l'ordre du carrousel) de la version v
static const tk_photo_t *nth_variant(char v, int k)
{
    for (int i = 0; i < photos_count(); i++) {
        const tk_photo_t *p = photos_get(i);
        if (p->variant == v && k-- == 0) return p;
    }
    return NULL;
}

// Photo à l'écran d'après la clé "<photo>:<p|l>"
static bool shown_photo(char *id, char *v)
{
    if (strlen(S.shown_key) != 14 || S.shown_key[12] != ':') {
        return false;
    }
    memcpy(id, S.shown_key, 12);
    id[12] = 0;
    *v = S.shown_key[13];
    return true;
}

// Copie d'une chaîne tronquée à n-1 octets (sans avertissement de troncature)
static void copy_cstr(char *dst, size_t n, const char *src)
{
    size_t l = strnlen(src, n - 1);
    memcpy(dst, src, l);
    dst[l] = 0;
}

static int64_t clock_now(void)
{
    int64_t now = 0;
    return board_rtc_get(&now) ? now : 0;
}

// Note la photo affichée dans l'historique (après un retour en arrière, la
// suite de l'historique est remplacée, comme dans un navigateur).
static void hist_push(const char *id)
{
    if (s_rtc.hist_len > 0 && strcmp(s_rtc.hist[s_rtc.hist_pos], id) == 0) {
        return;
    }
    int len = s_rtc.hist_len > 0 ? s_rtc.hist_pos + 1 : 0;
    if (len >= HIST_N) {
        memmove(s_rtc.hist[0], s_rtc.hist[1], (size_t)(HIST_N - 1) * sizeof(s_rtc.hist[0]));
        len = HIST_N - 1;
    }
    copy_cstr(s_rtc.hist[len], sizeof(s_rtc.hist[len]), id);
    s_rtc.hist_len = (int8_t)(len + 1);
    s_rtc.hist_pos = (int8_t)len;
}

// Empreinte du bandeau qu'aurait cette photo maintenant (0 = pas de bandeau)
static uint32_t band_for(const tk_photo_t *p, ui_band_t *b, int64_t now)
{
    ui_band_t tmp;
    ui_band_t *bb = b ? b : &tmp;
    if (!ui_band_prepare(bb, &S, p, &s_wx, now)) {
        return 0;
    }
    return ui_band_hash(bb);
}

static bool show_photo(const tk_photo_t *src, uint32_t flags)
{
    tk_photo_t p = *src;  // copie : l'index peut changer pendant la lecture
    uint8_t *z = zbuffer();
    uint8_t *fb = framebuffer();
    int hist_target = s_hist_target;
    s_hist_target = -1;
    if (!photos_read(&p, z) || !tk_inflate(z, p.zsize, fb, EPD_BUF_SIZE)) {
        ESP_LOGW(TAG, "photo %s illisible", p.id);
        return false;
    }
    // Les deux versions sont préparées pour 0° (portrait) et 90° (paysage) :
    // à 180° et 270°, il suffit de retourner l'image.
    if (S.rotation == 180 || S.rotation == 270) {
        gfx_rotate180(fb);
    }
    gfx_t g;
    gfx_init(&g, fb, S.rotation);
    ui_band_t band;
    uint32_t bh = band_for(&p, &band, clock_now());
    if (bh) {
        ui_draw_band(&g, &band);
    }
    ui_draw_overlays(&g, flags);
    photos_release_bus();  // la carte SD partage le bus SPI du panneau
    epd_show(fb);
    snprintf(S.shown_key, sizeof(S.shown_key), "%s:%c", p.id, p.variant);
    S.shown_flags = flags;
    S.shown_rot = S.rotation;
    S.shown_band = bh;
    store_save(&S);
    if (hist_target >= 0 && hist_target < s_rtc.hist_len) {
        s_rtc.hist_pos = (int8_t)hist_target;
    } else {
        hist_push(p.id);
    }
    return true;
}

static void show_welcome(uint32_t flags, const char *key)
{
    uint8_t *fb = framebuffer();
    gfx_t g;
    gfx_init(&g, fb, S.rotation);
    ui_welcome_screen(&g, &S, S.refresh_time);
    ui_draw_overlays(&g, flags);
    photos_release_bus();
    epd_show(fb);
    if (key) {
        snprintf(S.shown_key, sizeof(S.shown_key), "%s", key);
    } else if (strncmp(S.shown_key, "welcome", 7) != 0) {
        snprintf(S.shown_key, sizeof(S.shown_key), "welcome");
    }
    S.shown_flags = flags;
    S.shown_rot = S.rotation;
    S.shown_band = 0;
    store_save(&S);
}

// Photo suivante (dir = +1) ou précédente (dir = -1) du carrousel, dans l'ordre
// du serveur ou au hasard (en mode hasard, on se déplace d'abord dans
// l'historique des photos déjà vues).
static const tk_photo_t *car_pick(int dir)
{
    char v = variant_for(S.rotation);
    int n = count_variant(v);
    if (n == 0) {
        return NULL;
    }
    char cur[13] = "";
    char cv = 0;
    bool has = shown_photo(cur, &cv);
    int pos = -1;
    for (int k = 0, i = 0; has && i < photos_count(); i++) {
        const tk_photo_t *p = photos_get(i);
        if (p->variant != v) continue;
        if (strcmp(p->id, cur) == 0) pos = k;
        k++;
    }
    if (n == 1) {
        return nth_variant(v, 0);
    }
    if (S.car_random) {
        bool in_hist = s_rtc.hist_len > 0 && has && strcmp(s_rtc.hist[s_rtc.hist_pos], cur) == 0;
        if (in_hist) {
            for (int k = s_rtc.hist_pos + dir; k >= 0 && k < s_rtc.hist_len; k += dir) {
                const tk_photo_t *h = photos_find(s_rtc.hist[k], v);
                if (h && strcmp(h->id, cur) != 0) {
                    s_hist_target = k;
                    return h;
                }
            }
        }
        int r;
        do {
            r = (int)(esp_random() % (uint32_t)n);
        } while (r == pos);
        return nth_variant(v, r);
    }
    if (pos < 0) {
        return nth_variant(v, dir > 0 ? 0 : n - 1);
    }
    return nth_variant(v, (pos + dir + n) % n);
}

static bool car_step(uint32_t flags, int64_t now, int dir)
{
    const tk_photo_t *p = car_pick(dir);
    if (!p) {
        return false;
    }
    S.car_last = now;
    if (!show_photo(p, flags)) {
        store_save(&S);  // ne pas réessayer en boucle une photo illisible
        return false;
    }
    return true;
}

// Prochain changement automatique du carrousel (0 = aucun)
static int64_t car_next(void)
{
    if (!S.car_enabled || count_variant(variant_for(S.rotation)) < 2) {
        return 0;
    }
    int64_t t = S.car_last + (int64_t)S.car_every * 60;
    return t < S.car_hold ? S.car_hold : t;
}

static bool car_due(int64_t now)
{
    int64_t t = car_next();
    return t > 0 && now >= t - DUE_TOL;
}

// Photo actuellement affichée (dans la bonne version), ou NULL
static const tk_photo_t *current_photo(void)
{
    char id[13], v;
    return shown_photo(id, &v) ? photos_find(id, variant_for(S.rotation)) : NULL;
}

// Le bandeau (date du jour, météo) a changé depuis l'affichage ?
static bool band_changed(int64_t now)
{
    const tk_photo_t *p = current_photo();
    return p && band_for(p, NULL, now) != S.shown_band;
}

// Redessine l'écran : icônes changées, nouvelle orientation, retour après l'écran
// de configuration, nouvelle date dans le bandeau… Sans réseau.
static void redraw_current(uint32_t flags)
{
    char id[13], v;
    char want = variant_for(S.rotation);
    const tk_photo_t *p = shown_photo(id, &v) ? photos_find(id, want) : NULL;
    if (p && show_photo(p, flags)) {
        return;
    }
    if (strncmp(S.shown_key, "welcome", 7) == 0 || count_variant(want) == 0) {
        show_welcome(flags, NULL);
        return;
    }
    int64_t now = 0;
    board_rtc_get(&now);
    if (!car_step(flags, now, 1)) {
        show_welcome(flags, NULL);
    }
}

// Prochain réveil : synchronisation quotidienne, nouvel essai, ou carrousel.
__attribute__((noreturn)) static void plan_and_sleep(bool plugged)
{
    int64_t now = 0;
    if (!board_rtc_get(&now)) {
        // pas d'heure fiable (jamais synchronisé) : on réessaie dans quelques heures
        s_rtc.target = 0;
        wait_keys_released();
        deep_sleep(plugged ? MAX_SLEEP_PLUGGED_S : 6 * 3600);
    }
    if (s_rtc.next_daily <= 0) {
        s_rtc.next_daily = now + 86400;
    }
    int64_t next = s_rtc.next_daily;
    if (s_rtc.retry_at > 0 && s_rtc.retry_at < next) next = s_rtc.retry_at;
    int64_t c = car_next();
    if (c > 0 && c < next) next = c;
    if (next < now + 60) next = now + 60;
    s_rtc.target = next;
    ESP_LOGI(TAG, "prochain réveil dans %lld s", (long long)(next - now));
    sleep_until(next, plugged);
}

// Synchronisation ratée : icône « WiFi barré », le carrousel continue.
__attribute__((noreturn)) static void offline(bool by_button, const power_status_t *p, const char *why)
{
    ESP_LOGW(TAG, "synchronisation ratée : %s", why);
    net_stop();
    s_rtc.fails++;
    if (by_button) {
        error_beep();
    }
    int64_t now = 0;
    bool have = board_rtc_get(&now);
    uint32_t flags = ui_overlay_flags(p, S.battery_icon, s_rtc.fails);
    bool stepped = have && car_due(now) && car_step(flags, now, 1);
    if (!stepped && (flags != S.shown_flags || strcmp(S.shown_key, "setup") == 0 || (have && band_changed(now)))) {
        redraw_current(flags);
    }
    if (have) {
        s_rtc.retry_at = s_rtc.fails == 1 ? now + RETRY_S : 0;
        if (s_rtc.next_daily > 0) {
            while (s_rtc.next_daily <= now + 60) {
                s_rtc.next_daily += 86400;  // on garde le rythme quotidien hors ligne
            }
        }
    }
    plan_and_sleep(p->plugged);
}

// ---------------------------------------------------------------------------
// Synchronisation avec le serveur

// Met la mémoire du cadre en accord avec le carrousel du serveur. Si tout ne
// tient pas (flash interne), on garde les photos les plus récentes. Les photos
// manquantes sont copiées depuis la flash (carte SD neuve) ou téléchargées,
// les plus récentes d'abord, dans le temps imparti.
static void car_sync(const sync_resp_t *r, const char *pin_id, char pin_v, bool plugged)
{
    int n = r->car_count;
    char (*ids)[13] = NULL;
    bool *sel = NULL;
    if (n > 0) {
        ids = heap_caps_malloc((size_t)n * 13, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
        sel = heap_caps_calloc((size_t)n, sizeof(bool), MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
        if (!ids || !sel) {
            free(ids);
            free(sel);
            return;
        }
    }
    // Sélection : du plus récent (fin de liste) au plus ancien, tant que ça tient
    uint64_t cap = photos_capacity(), acc = 0;
    int nsel = 0, skipped = 0;
    for (int i = n - 1; i >= 0; i--) {
        uint64_t need = photos_footprint((uint32_t)r->car[i].zsize);
        if (acc + need <= cap) {
            acc += need;
            sel[i] = true;
            copy_cstr(ids[nsel++], 13, r->car[i].id);
        } else {
            skipped++;
        }
    }
    if (skipped) {
        ESP_LOGW(TAG, "carrousel : %d photo(s) ne tiennent pas en mémoire (les plus anciennes)", skipped);
    }
    int removed = photos_retain((const char(*)[13])ids, nsel, r->variant, pin_id, pin_v);
    if (removed) {
        ESP_LOGI(TAG, "carrousel : %d photo(s) retirée(s)", removed);
    }
    int64_t t0 = esp_timer_get_time();
    int64_t budget = plugged ? DOWNLOAD_BUDGET_PLUGGED_US : DOWNLOAD_BUDGET_US;
    int added = 0, copied = 0;
    for (int i = n - 1; i >= 0; i--) {
        if (!sel[i]) continue;
        const car_item_t *it = &r->car[i];
        const tk_photo_t *have = photos_find(it->id, r->variant);
        if (have && have->crc == it->crc) {
            photos_set_order(it->id, r->variant, (uint32_t)i);
            photos_set_text(it->id, r->variant, it->caption, it->sender);  // légende modifiée ?
            continue;
        }
        if (esp_timer_get_time() - t0 > budget) {
            break;  // la suite au prochain réveil
        }
        uint8_t *z = zbuffer();
        if (photos_copy_from_flash(it->id, r->variant, it->crc, z)) {
            photos_set_order(it->id, r->variant, (uint32_t)i);
            copied++;
            continue;
        }
        if (api_download(&S, it->id, r->variant, z, it->zsize, it->crc) != API_OK) {
            break;
        }
        tk_photo_t meta = {0};
        copy_cstr(meta.id, sizeof(meta.id), it->id);
        meta.variant = r->variant;
        meta.order = (uint32_t)i;
        meta.crc = it->crc;
        meta.zsize = (uint32_t)it->zsize;
        copy_cstr(meta.caption, sizeof(meta.caption), it->caption);
        copy_cstr(meta.sender, sizeof(meta.sender), it->sender);
        esp_err_t err = photos_put(&meta, z);
        if (err != ESP_OK) {
            ESP_LOGW(TAG, "écriture de la photo %s impossible (%s)", it->id, esp_err_to_name(err));
            break;
        }
        added++;
    }
    photos_commit(true);
    if (added || copied) {
        ESP_LOGI(TAG, "carrousel : %d téléchargée(s), %d copiée(s), %d en mémoire", added, copied, photos_count());
    }
    free(ids);
    free(sel);
}

// Prévisions météo : une fois par jour (ou après 3 h), si le lieu est réglé
static void weather_refresh(int64_t now, bool daily)
{
    if (!S.wx_enabled || (S.wx_lat_e4 == 0 && S.wx_lon_e4 == 0)) {
        return;
    }
    bool same_place = s_wx.lat_e4 == S.wx_lat_e4 && s_wx.lon_e4 == S.wx_lon_e4;
    if (daily || !same_place || now - s_wx.fetched_at > WX_MAX_AGE_S) {
        weather_fetch(S.wx_lat_e4, S.wx_lon_e4, now, &s_wx);
    }
}

// Photo de la pile ou photo demandée dans l'appli : prise en mémoire si besoin
// (téléchargée), légende à jour. NULL si le téléchargement a échoué.
static const tk_photo_t *fetch_shown(const sync_resp_t *r, uint32_t order)
{
    const tk_photo_t *ph = photos_find(r->show_id, r->variant);
    if (ph && ph->crc == r->show_crc) {
        photos_set_text(r->show_id, r->variant, r->show_caption, r->show_sender);
        return photos_find(r->show_id, r->variant);
    }
    ESP_LOGI(TAG, "téléchargement de la photo %s", r->show_id);
    uint8_t *z = zbuffer();
    tk_photo_t meta = {0};
    copy_cstr(meta.id, sizeof(meta.id), r->show_id);
    meta.variant = r->variant;
    meta.order = order;
    meta.crc = r->show_crc;
    meta.zsize = (uint32_t)r->show_zsize;
    copy_cstr(meta.caption, sizeof(meta.caption), r->show_caption);
    copy_cstr(meta.sender, sizeof(meta.sender), r->show_sender);
    if (r->show_zsize <= 0 || r->show_zsize > ZBUF_SIZE ||
        api_download(&S, r->show_id, r->variant, z, r->show_zsize, r->show_crc) != API_OK ||
        photos_put(&meta, z) != ESP_OK) {
        return NULL;
    }
    return photos_find(r->show_id, r->variant);
}

// reason : "boot", "timer" ou "refresh" (bouton « rafraîchir »)
__attribute__((noreturn)) static void run_cycle(const char *reason)
{
    bool by_button = strcmp(reason, "refresh") == 0;
    power_status_t p;
    board_read_power(&p);

    if (!p.plugged && p.mv > 0 && p.mv < 3300) {
        // Batterie à plat : on ne tente rien qui pourrait provoquer une coupure.
        ESP_LOGW(TAG, "batterie critique, sommeil jusqu'à la recharge");
        deep_sleep(0);
    }
    storage_open(true, false);  // cherche aussi une carte SD

    if (net_connect(S.ssid, S.pass, 15000) != NET_OK) {
        offline(by_button, &p, "WiFi");
    }

    sync_req_t q = {
        .reason = reason,
        .power = p,
        .rssi = net_rssi(),
        .shown_flags = S.shown_flags,
        .fails = s_rtc.fails,
        .photo_count = photos_count(),
        .sd_format_done = S.sd_format_done,
    };
    photos_info(&q.storage);
    sync_resp_t *r = &s_resp;
    api_result_t ar = api_sync(&S, &q, r);
    if (ar == API_ERR_AUTH) {
        // Le serveur ne connaît plus ce cadre (données effacées ?) : on se réenregistre.
        ESP_LOGW(TAG, "cadre inconnu du serveur, nouvel enregistrement");
        if (api_register(&S, NULL, NULL, 0) == API_OK) {
            ar = api_sync(&S, &q, r);
        }
    }
    if (ar != API_OK) {
        offline(by_button, &p, "serveur");
    }

    s_rtc.fails = 0;
    s_rtc.retry_at = 0;
    board_rtc_set(r->now);
    ota_mark_valid();

    // Réglages transmis par le serveur
    S.rotation = r->rotation;
    snprintf(S.name, sizeof(S.name), "%.48s", r->name);
    if (r->battery_icon[0]) snprintf(S.battery_icon, sizeof(S.battery_icon), "%.7s", r->battery_icon);
    if (r->refresh_time[0]) snprintf(S.refresh_time, sizeof(S.refresh_time), "%.7s", r->refresh_time);
    S.car_enabled = r->car_enabled;
    S.car_random = r->car_random;
    S.car_every = r->car_every;
    S.show_date = r->band_date;
    S.show_caption = r->band_caption;
    S.wx_enabled = r->wx_enabled;
    S.wx_lat_e4 = r->wx_lat_e4;
    S.wx_lon_e4 = r->wx_lon_e4;
    S.tz_offset = r->tz_offset;
    S.tz_next = r->tz_next;
    S.tz_next_offset = r->tz_next_offset;
    store_save(&S);

    // Carte SD à formater (demandé par le propriétaire dans l'appli)
    if (r->sd_format > 0 && r->sd_format != S.sd_format_done) {
        storage_open(true, true);
        S.sd_format_done = r->sd_format;
        store_save(&S);
    }

    if (r->ota) {
        ota_update(r->ota_url);  // redémarre si la mise à jour réussit
    }

    // Prévisions météo du jour (bandeau)
    weather_refresh(r->now, !by_button);

    // 1. Photo du jour (pile) ou photo demandée dans l'appli : téléchargée si
    //    besoin, gardée en mémoire puis confirmée
    const tk_photo_t *fresh = NULL;
    bool picked = strcmp(r->show_type, "pick") == 0;
    if (strcmp(r->show_type, "image") == 0 || picked) {
        fresh = fetch_shown(r, 0xFFFFFFFFu);
        if (!fresh) {
            api_sync_free(r);
            offline(by_button, &p, "téléchargement");
        }
        api_ack(&S, r->show_id, r->show_key);
    } else if (strcmp(r->show_type, "welcome") == 0 && strcmp(S.shown_key, r->show_key) != 0) {
        api_ack(&S, "welcome", r->show_key);
    }

    // 2. Carrousel : la mémoire du cadre suit la liste du serveur
    char pin_id[13] = "";
    char pin_v = 0;
    if (fresh) {
        snprintf(pin_id, sizeof(pin_id), "%s", fresh->id);
        pin_v = fresh->variant;
    } else {
        shown_photo(pin_id, &pin_v);
    }
    car_sync(r, pin_id[0] ? pin_id : NULL, pin_v, p.plugged);
    if (fresh) {
        fresh = photos_find(pin_id, pin_v);  // l'index a pu être réorganisé
    }
    net_stop();  // le WiFi n'est plus utile pendant les ~25 s de rafraîchissement

    // 3. Affichage
    int64_t now = r->now;
    board_rtc_get(&now);
    s_rtc.next_daily = r->now + (r->next_daily_s > 0 ? r->next_daily_s : 86400);
    uint32_t flags = ui_overlay_flags(&p, S.battery_icon, 0);
    bool changed_view = flags != S.shown_flags || S.shown_rot != S.rotation || strcmp(S.shown_key, "setup") == 0 ||
                        band_changed(now);
    if (fresh) {
        if (show_photo(fresh, flags)) {
            // la photo du jour reste affichée jusqu'à la prochaine synchronisation
            // quotidienne ; une photo demandée suit le rythme du carrousel
            S.car_last = now;
            S.car_hold = picked ? 0 : s_rtc.next_daily - 60;
            store_save(&S);
        }
    } else if (strcmp(r->show_type, "welcome") == 0) {
        if (strcmp(S.shown_key, r->show_key) != 0 || changed_view) {
            show_welcome(flags, r->show_key);
        }
    } else {
        char id[13], v;
        bool displayable = shown_photo(id, &v) && photos_find(id, variant_for(S.rotation));
        bool advance = r->show_advance || !displayable || (strcmp(r->show_type, "carousel") == 0 && car_due(now));
        if (advance && car_step(flags, now, 1)) {
            ESP_LOGI(TAG, "carrousel : %s", S.shown_key);
        } else if (changed_view) {
            redraw_current(flags);
        } else if (by_button) {
            board_beep(2000, 40);  // rien de nouveau : accusé de réception discret
        }
    }
    api_sync_free(r);
    plan_and_sleep(p.plugged);
}

// ---------------------------------------------------------------------------
// Boutons ← / → : photo précédente ou suivante, sans WiFi. Retourne seulement
// s'il n'y a rien à faire défiler (on synchronise alors, comme « rafraîchir »).

static void nav_offline(int dir)
{
    power_status_t p;
    board_read_power(&p);
    if (!p.plugged && p.mv > 0 && p.mv < 3300) {
        deep_sleep(0);
    }
    storage_open(false, false);
    if (count_variant(variant_for(S.rotation)) < 2) {
        return;
    }
    int64_t now = clock_now();
    uint32_t flags = ui_overlay_flags(&p, S.battery_icon, s_rtc.fails);
    S.car_hold = 0;  // on quitte la photo du jour : le carrousel reprend son rythme
    if (car_step(flags, now, dir)) {
        ESP_LOGI(TAG, "bouton %s : %s", dir > 0 ? "→" : "←", S.shown_key);
    } else {
        error_beep();
    }
    plan_and_sleep(p.plugged);
}

// ---------------------------------------------------------------------------
// Configuration Bluetooth

static void status_json(const char *st, const char *msg)
{
    cJSON *j = cJSON_CreateObject();
    cJSON_AddStringToObject(j, "st", st);
    cJSON_AddStringToObject(j, "id", S.id);
    cJSON_AddStringToObject(j, "msg", msg ? msg : "");
    char *txt = cJSON_PrintUnformatted(j);
    cJSON_Delete(j);
    if (txt) {
        ble_prov_set_status(txt);
        cJSON_free(txt);
    }
}

__attribute__((noreturn)) static void run_setup(void)
{
    ESP_LOGI(TAG, "mode appairage");
    board_led(true);
    net_stop();
    // Liste des réseaux visibles, proposée dans l'appli (allume aussi la radio)
    char *wifi = malloc(512);
    net_scan_json(wifi, 512);
    store_ensure_identity(&S);
    char ble_name[20];
    snprintf(ble_name, sizeof(ble_name), "TeleInk-%.5s", S.id);

    char info[256];
    snprintf(info, sizeof(info),
             "{\"id\":\"%s\",\"model\":\"%s\",\"fw\":\"%s\",\"w\":%d,\"h\":%d,\"server\":\"%s\"}", S.id,
             BOARD_MODEL, TK_FW_VERSION, EPD_W, EPD_H, S.server[0] ? S.server : CONFIG_TELEINK_DEFAULT_SERVER);
    if (!ble_prov_start(ble_name, info, wifi)) {
        free(wifi);
        deep_sleep(0);
    }
    free(wifi);

    // L'écran de configuration remplace la photo : il faudra la redessiner ensuite
    snprintf(S.shown_key, sizeof(S.shown_key), "setup");
    store_save(&S);
    uint8_t *fb = framebuffer();
    gfx_t g;
    gfx_init(&g, fb, S.rotation);
    // QR code vers la page d'installation de l'appli, si le cadre connaît son serveur
    const char *srv = S.server[0] ? S.server : CONFIG_TELEINK_DEFAULT_SERVER;
    char app_url[160] = "";
    if (srv[0]) snprintf(app_url, sizeof(app_url), "%s/app.php", srv);
    ui_setup_screen(&g, app_url);
    epd_show(fb);

    char *cfg = malloc(1024);
    int64_t deadline = esp_timer_get_time() / 1000 + SETUP_TIMEOUT_MS;
    while (1) {
        int64_t left = deadline - esp_timer_get_time() / 1000;
        if (left <= 0 || !ble_prov_wait_config(cfg, 1024, (int)left)) {
            ESP_LOGW(TAG, "délai d'appairage dépassé");
            ble_prov_stop();
            free(cfg);
            if (store_provisioned(&S)) {
                // Déjà configuré auparavant : on reprend le fonctionnement normal
                // (la photo remplace aussitôt l'écran de configuration).
                board_led(false);
                run_cycle("timer");
            }
            deep_sleep(0);  // un appui long relancera l'appairage
        }
        cJSON *j = cJSON_Parse(cfg);
        if (!j) {
            status_json("bad_json", "Configuration illisible");
            continue;
        }
        const cJSON *jssid = cJSON_GetObjectItemCaseSensitive(j, "ssid");
        const cJSON *jpass = cJSON_GetObjectItemCaseSensitive(j, "pass");
        const cJSON *jserver = cJSON_GetObjectItemCaseSensitive(j, "server");
        const cJSON *jname = cJSON_GetObjectItemCaseSensitive(j, "name");
        const cJSON *jowner = cJSON_GetObjectItemCaseSensitive(j, "owner");
        if (!cJSON_IsString(jssid) || !jssid->valuestring[0]) {
            status_json("bad_json", "Réseau WiFi manquant");
            cJSON_Delete(j);
            continue;
        }
        char ssid[33], pass[65], server[129], owner[33];
        snprintf(ssid, sizeof(ssid), "%s", jssid->valuestring);
        snprintf(pass, sizeof(pass), "%s", cJSON_IsString(jpass) ? jpass->valuestring : "");
        snprintf(server, sizeof(server), "%s",
                 cJSON_IsString(jserver) && jserver->valuestring[0] ? jserver->valuestring
                                                                    : CONFIG_TELEINK_DEFAULT_SERVER);
        snprintf(owner, sizeof(owner), "%s", cJSON_IsString(jowner) ? jowner->valuestring : "");
        server_url_upgrade(server, sizeof(server));
        if (!server[0]) {
            // Version publique du firmware, et l'appli n'a pas donné de serveur
            status_json("no_server", "Adresse du serveur manquante");
            cJSON_Delete(j);
            continue;
        }
        if (cJSON_IsString(jname) && jname->valuestring[0]) {
            snprintf(S.name, sizeof(S.name), "%s", jname->valuestring);
        }
        cJSON_Delete(j);

        status_json("connecting", "Connexion au WiFi…");
        net_result_t nr = net_connect(ssid, pass, 20000);
        if (nr != NET_OK) {
            status_json(nr == NET_ERR_AUTH ? "wifi_auth" : (nr == NET_ERR_NOT_FOUND ? "wifi_notfound" : "wifi_fail"),
                        nr == NET_ERR_AUTH ? "Mot de passe WiFi refusé" : "Impossible de rejoindre ce réseau");
            continue;
        }
        status_json("registering", "Enregistrement auprès du serveur…");
        tk_settings_t trial = S;
        snprintf(trial.server, sizeof(trial.server), "%s", server);
        char err[96] = "";
        if (api_register(&trial, owner, err, sizeof(err)) != API_OK) {
            status_json("server_fail", err[0] ? err : "Serveur injoignable");
            net_stop();
            continue;
        }
        snprintf(S.ssid, sizeof(S.ssid), "%s", ssid);
        snprintf(S.pass, sizeof(S.pass), "%s", pass);
        snprintf(S.server, sizeof(S.server), "%s", server);
        S.registered = true;
        store_save(&S);
        status_json("ok", "Cadre configuré");
        break;
    }
    free(cfg);
    vTaskDelay(pdMS_TO_TICKS(4000));  // laisse l'appli lire le statut final
    ble_prov_stop();
    board_led(false);
    board_beep(2400, 80);
    s_rtc.fails = 0;
    s_rtc.retry_at = 0;
    run_cycle("boot");
}

// ---------------------------------------------------------------------------
// Remise à zéro (bouton maintenu 10 s) : le cadre redevient neuf.

__attribute__((noreturn)) static void factory_reset(void)
{
    ESP_LOGW(TAG, "remise à zéro");
    board_led(true);
    // 1. Le serveur oublie ce cadre (photos, propriétaires, invités), si le WiFi répond
    if (store_provisioned(&S) && net_connect(S.ssid, S.pass, 10000) == NET_OK) {
        api_result_t r = api_reset(&S);
        ESP_LOGI(TAG, "serveur : %s", r == API_OK ? "cadre effacé" : "injoignable (données laissées)");
        net_stop();
    }
    // 2. Photos (flash et carte SD), puis WiFi, réglages et identité
    photos_wipe();
    store_erase();
    memset(&s_rtc, 0, sizeof(s_rtc));
    board_beep(1800, 150);
    vTaskDelay(pdMS_TO_TICKS(100));
    board_beep(1400, 150);
    vTaskDelay(pdMS_TO_TICKS(100));
    board_beep(1000, 400);
    board_led(false);
    // Redémarrage : écran « Bonjour ! » et appairage, avec une nouvelle identité
    esp_restart();
    while (1) {
    }
}

// ---------------------------------------------------------------------------

static bool woke_by(int cause)
{
#if ESP_IDF_VERSION >= ESP_IDF_VERSION_VAL(6, 0, 0)
    return (esp_sleep_get_wakeup_causes() & (1UL << cause)) != 0;
#else
    return esp_sleep_get_wakeup_cause() == cause;
#endif
}

void app_main(void)
{
    bool by_timer = woke_by(ESP_SLEEP_WAKEUP_TIMER);
    bool by_button = woke_by(ESP_SLEEP_WAKEUP_EXT1);
    uint64_t wake_keys = by_button ? esp_sleep_get_ext1_wakeup_status() : 0;  // bouton qui a réveillé
    board_init_early();
    if (by_button) {
        wake_keys |= board_keys_down_mask();
    }
    if (s_rtc.magic != RTC_MAGIC) {
        memset(&s_rtc, 0, sizeof(s_rtc));
        s_rtc.magic = RTC_MAGIC;
    }
    ESP_LOGI(TAG, "TeleInk %s — réveil %s", TK_FW_VERSION,
             by_button ? "bouton" : (by_timer ? "minuterie" : "démarrage"));

    if (by_button) {
        board_led(true);
        board_beep(2700, 60);
    }
    store_init();
    store_load(&S);
    weather_load(&s_wx);
    board_i2c_init();
    net_init();

    // Bouton maintenu 5 s (au réveil ou à la mise sous tension) : configuration
    // Bluetooth (double bip). Toujours maintenu jusqu'à 10 s : remise à zéro (trois bips).
    bool want_setup = false;
    if (by_button || !by_timer) {
        int64_t t0 = esp_timer_get_time();
        while (board_any_key_down()) {
            int64_t held_ms = (esp_timer_get_time() - t0) / 1000;
            if (!want_setup && held_ms > HOLD_FOR_SETUP_MS) {
                want_setup = true;
                board_beep(2400, 80);
                vTaskDelay(pdMS_TO_TICKS(100));
                board_beep(2400, 80);
            }
            if (held_ms > HOLD_FOR_RESET_MS) {
                factory_reset();
            }
            vTaskDelay(pdMS_TO_TICKS(50));
        }
    }
    if (want_setup || !store_provisioned(&S)) {
        run_setup();
    }

    // Réveil par minuterie : sans WiFi tant que la synchronisation quotidienne
    // (ou le nouvel essai) n'est pas due.
    int64_t now;
    if (by_timer && board_rtc_get(&now)) {
        bool sync_due = s_rtc.next_daily <= 0 || now >= s_rtc.next_daily - DUE_TOL ||
                        (s_rtc.retry_at > 0 && now >= s_rtc.retry_at - DUE_TOL);
        if (!sync_due) {
            power_status_t p;
            board_read_power(&p);
            if (!p.plugged && p.mv > 0 && p.mv < 3300) {
                deep_sleep(0);
            }
            storage_open(false, false);  // carte SD seulement si elle était utilisée
            uint32_t flags = ui_overlay_flags(&p, S.battery_icon, s_rtc.fails);
            if (s_rtc.target > 0 && now < s_rtc.target - 60) {
                // réveil anticipé (dérive de l'horloge) : seulement l'icône de charge
                if (flags != S.shown_flags) redraw_current(flags);
                sleep_until(s_rtc.target, p.plugged);
            }
            if (!(car_due(now) && car_step(flags, now, 1)) && (flags != S.shown_flags || band_changed(now))) {
                redraw_current(flags);
            }
            plan_and_sleep(p.plugged);
        }
    }

    // ← / → : on change de photo sans WiFi ; « rafraîchir » : synchronisation
    if (by_button && !(wake_keys & (1ULL << PIN_KEY_REFRESH))) {
        if (wake_keys & (1ULL << PIN_KEY_RIGHT)) {
            nav_offline(1);
        } else if (wake_keys & (1ULL << PIN_KEY_LEFT)) {
            nav_offline(-1);
        }
    }
    run_cycle(by_button ? "refresh" : (by_timer ? "timer" : "boot"));
}
