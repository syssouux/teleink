// api.c — requêtes HTTP(S) vers le serveur TeleInk

#include "api.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "cJSON.h"
#include "esp_crt_bundle.h"
#include "esp_heap_caps.h"
#include "esp_http_client.h"
#include "esp_log.h"
#include "sdkconfig.h"
#include "version.h"

static const char *TAG = "api";
#define RESP_MAX (2 * 1024 * 1024)  // réponse de synchronisation (liste du carrousel comprise)

static void *psram_malloc(size_t n)
{
    void *p = heap_caps_malloc(n, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    return p ? p : malloc(n);
}

// cJSON alloue en PSRAM : une liste de plusieurs milliers de photos ne doit pas
// épuiser la RAM interne (réservée au WiFi et au TLS).
static void json_init(void)
{
    static bool done;
    if (!done) {
        cJSON_Hooks h = {.malloc_fn = psram_malloc, .free_fn = free};
        cJSON_InitHooks(&h);
        done = true;
    }
}

static void build_url(const tk_settings_t *s, const char *action, char *out, size_t len)
{
    const char *base = s->server;
    size_t bl = strlen(base);
    const char *slash = (bl && base[bl - 1] == '/') ? "" : "/";
    snprintf(out, len, "%s%sapi.php?a=%s", base, slash, action);
}

static esp_http_client_handle_t open_client(const char *url, esp_http_client_method_t method,
                                            const tk_settings_t *s)
{
    esp_http_client_config_t cfg = {
        .url = url,
        .method = method,
        .timeout_ms = 15000,
        .crt_bundle_attach = esp_crt_bundle_attach,
        .buffer_size = 2048,
        .buffer_size_tx = 1024,
        .keep_alive_enable = false,
        .user_agent = "TeleInk/" TK_FW_VERSION,
    };
    esp_http_client_handle_t c = esp_http_client_init(&cfg);
    if (c && s) {
        esp_http_client_set_header(c, "X-TeleInk-Id", s->id);
        esp_http_client_set_header(c, "X-TeleInk-Key", s->key);
    }
    return c;
}

// POST JSON -> réponse JSON (allouée en PSRAM, à libérer avec free()).
// Retourne le code HTTP (<0 si erreur réseau).
static int post_json(const tk_settings_t *s, const char *action, const char *body, char **resp_out,
                     size_t resp_max)
{
    *resp_out = NULL;
    char url[256];
    build_url(s, action, url, sizeof(url));
    esp_http_client_handle_t c = open_client(url, HTTP_METHOD_POST, s);
    if (!c) {
        return -1;
    }
    esp_http_client_set_header(c, "Content-Type", "application/json");
    int status = -1;
    size_t blen = strlen(body);
    if (esp_http_client_open(c, (int)blen) == ESP_OK) {
        if (esp_http_client_write(c, body, (int)blen) == (int)blen) {
            esp_http_client_fetch_headers(c);
            status = esp_http_client_get_status_code(c);
            size_t cap = 8192, total = 0;
            char *buf = psram_malloc(cap);
            int r = 1;
            while (buf && r > 0) {
                if (total + 1 >= cap) {
                    if (cap >= resp_max) break;  // réponse trop grande : tronquée (JSON invalide)
                    size_t ncap = cap * 2 > resp_max ? resp_max : cap * 2;
                    char *nb = heap_caps_realloc(buf, ncap, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
                    if (!nb) break;
                    buf = nb;
                    cap = ncap;
                }
                r = esp_http_client_read(c, buf + total, (int)(cap - 1 - total));
                if (r > 0) total += (size_t)r;
            }
            if (buf) {
                buf[total] = 0;
                *resp_out = buf;
            }
        }
        esp_http_client_close(c);
    } else {
        ESP_LOGW(TAG, "serveur injoignable : %s", url);
    }
    esp_http_client_cleanup(c);
    return status;
}

static void copy_str(const cJSON *obj, const char *key, char *out, size_t len)
{
    const cJSON *v = cJSON_GetObjectItemCaseSensitive(obj, key);
    if (cJSON_IsString(v) && v->valuestring) {
        snprintf(out, len, "%s", v->valuestring);
    }
}

static double get_num(const cJSON *obj, const char *key, double def)
{
    const cJSON *v = cJSON_GetObjectItemCaseSensitive(obj, key);
    return cJSON_IsNumber(v) ? v->valuedouble : def;
}

api_result_t api_register(const tk_settings_t *s, const char *owner, char *err_msg, size_t err_len)
{
    json_init();
    cJSON *b = cJSON_CreateObject();
    if (owner && owner[0]) {
        cJSON_AddStringToObject(b, "owner", owner);
    }
    cJSON_AddStringToObject(b, "id", s->id);
    cJSON_AddStringToObject(b, "key", s->key);
    cJSON_AddStringToObject(b, "model", BOARD_MODEL);
    cJSON_AddNumberToObject(b, "w", EPD_W);
    cJSON_AddNumberToObject(b, "h", EPD_H);
    cJSON_AddStringToObject(b, "fw", TK_FW_VERSION);
    cJSON_AddNumberToObject(b, "fw_code", TK_FW_CODE);
    if (CONFIG_TELEINK_REGISTER_CODE[0]) {
        // Serveur familial fermé : seuls les cadres de la version « famille » s'inscrivent
        cJSON_AddStringToObject(b, "code", CONFIG_TELEINK_REGISTER_CODE);
    }
    char *body = cJSON_PrintUnformatted(b);
    cJSON_Delete(b);
    if (!body) {
        return API_ERR_PROTO;
    }
    char *resp = NULL;
    int st = post_json(s, "device_register", body, &resp, 16384);
    free(body);
    api_result_t res = API_ERR_NET;
    if (st > 0 && resp) {
        cJSON *j = cJSON_Parse(resp);
        const cJSON *ok = j ? cJSON_GetObjectItemCaseSensitive(j, "ok") : NULL;
        if (cJSON_IsTrue(ok)) {
            res = API_OK;
        } else {
            res = (st == 401 || st == 403 || st == 409) ? API_ERR_AUTH : API_ERR_PROTO;
            if (j && err_msg) copy_str(j, "error", err_msg, err_len);
        }
        cJSON_Delete(j);
    }
    free(resp);
    return res;
}

static const char *sd_name(ph_sd_state_t st)
{
    return st == PH_SD_OK ? "ok" : (st == PH_SD_UNREADABLE ? "unreadable" : "none");
}

// Fiche [id, taille, crc] ou [id, taille, crc, message, prénom] (format compact)
static bool parse_item(const cJSON *it, car_item_t *ci)
{
    memset(ci, 0, sizeof(*ci));
    if (!cJSON_IsArray(it) || cJSON_GetArraySize(it) < 3) return false;
    const cJSON *a = cJSON_GetArrayItem(it, 0), *b = cJSON_GetArrayItem(it, 1), *c = cJSON_GetArrayItem(it, 2);
    if (!cJSON_IsString(a) || strlen(a->valuestring) != 12 || !cJSON_IsNumber(b) || !cJSON_IsNumber(c)) return false;
    snprintf(ci->id, sizeof(ci->id), "%s", a->valuestring);
    ci->zsize = (int)b->valuedouble;
    ci->crc = (uint32_t)c->valuedouble;
    const cJSON *cap = cJSON_GetArrayItem(it, 3), *snd = cJSON_GetArrayItem(it, 4);
    if (cJSON_IsString(cap)) snprintf(ci->caption, sizeof(ci->caption), "%s", cap->valuestring);
    if (cJSON_IsString(snd)) snprintf(ci->sender, sizeof(ci->sender), "%s", snd->valuestring);
    return ci->zsize > 0 && ci->zsize <= PH_ZMAX;
}

void api_sync_free(sync_resp_t *out)
{
    free(out->car);
    out->car = NULL;
    out->car_count = 0;
}

api_result_t api_sync(const tk_settings_t *s, const sync_req_t *q, sync_resp_t *out)
{
    json_init();
    api_sync_free(out);
    memset(out, 0, sizeof(*out));
    cJSON *b = cJSON_CreateObject();
    cJSON_AddStringToObject(b, "id", s->id);
    cJSON_AddStringToObject(b, "key", s->key);
    cJSON_AddStringToObject(b, "reason", q->reason);
    cJSON_AddNumberToObject(b, "mv", q->power.mv);
    cJSON_AddNumberToObject(b, "pct", q->power.pct);
    cJSON_AddBoolToObject(b, "plugged", q->power.plugged);
    cJSON_AddBoolToObject(b, "charging", q->power.charging);
    cJSON_AddNumberToObject(b, "rssi", q->rssi);
    cJSON_AddStringToObject(b, "fw", TK_FW_VERSION);
    cJSON_AddNumberToObject(b, "fw_code", TK_FW_CODE);
    cJSON_AddStringToObject(b, "model", BOARD_MODEL);
    cJSON_AddNumberToObject(b, "w", EPD_W);
    cJSON_AddNumberToObject(b, "h", EPD_H);
    cJSON_AddStringToObject(b, "shown_key", s->shown_key);
    cJSON_AddNumberToObject(b, "shown_flags", q->shown_flags);
    cJSON_AddNumberToObject(b, "fails", q->fails);
    cJSON *stg = cJSON_AddObjectToObject(b, "storage");
    cJSON_AddStringToObject(stg, "medium", q->storage.on_sd ? "sd" : "flash");
    cJSON_AddStringToObject(stg, "sd", sd_name(q->storage.sd));
    cJSON_AddNumberToObject(stg, "count", q->photo_count);
    cJSON_AddNumberToObject(stg, "total_mb", (double)(q->storage.total >> 20));
    cJSON_AddNumberToObject(stg, "used_mb", (double)(q->storage.used >> 20));
    cJSON_AddNumberToObject(b, "sd_format_done", (double)q->sd_format_done);
    char *body = cJSON_PrintUnformatted(b);
    cJSON_Delete(b);
    if (!body) {
        return API_ERR_PROTO;
    }
    char *resp = NULL;
    int st = post_json(s, "device_sync", body, &resp, RESP_MAX);
    free(body);
    if (st < 0) {
        free(resp);
        return API_ERR_NET;
    }
    if (st == 401 || st == 403) {
        free(resp);
        return API_ERR_AUTH;
    }
    cJSON *j = resp ? cJSON_Parse(resp) : NULL;
    free(resp);
    if (!j || !cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(j, "ok"))) {
        ESP_LOGW(TAG, "réponse sync invalide (HTTP %d)", st);
        cJSON_Delete(j);
        return API_ERR_PROTO;
    }
    out->now = (int64_t)get_num(j, "now", 0);
    out->next_daily_s = (int64_t)get_num(j, "next_daily_s", 86400);
    const cJSON *show = cJSON_GetObjectItemCaseSensitive(j, "show");
    if (cJSON_IsObject(show)) {
        copy_str(show, "type", out->show_type, sizeof(out->show_type));
        copy_str(show, "id", out->show_id, sizeof(out->show_id));
        copy_str(show, "key", out->show_key, sizeof(out->show_key));
        copy_str(show, "caption", out->show_caption, sizeof(out->show_caption));
        copy_str(show, "sender", out->show_sender, sizeof(out->show_sender));
        out->show_crc = (uint32_t)get_num(show, "crc32", 0);
        out->show_zsize = (int)get_num(show, "zsize", 0);
        out->show_advance = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(show, "advance"));
    }
    char v[4] = "p";
    copy_str(j, "variant", v, sizeof(v));
    out->variant = v[0] == 'l' ? 'l' : 'p';
    const cJSON *car = cJSON_GetObjectItemCaseSensitive(j, "carousel");
    out->car_enabled = true;
    out->car_every = 1440;
    if (cJSON_IsObject(car)) {
        out->car_enabled = !cJSON_IsFalse(cJSON_GetObjectItemCaseSensitive(car, "enabled"));
        char order[16] = "";
        copy_str(car, "order", order, sizeof(order));
        out->car_random = strcmp(order, "random") == 0;
        out->car_every = (int)get_num(car, "every_min", 1440);
        if (out->car_every < 360) out->car_every = 360;  // 6 h au minimum (batterie)
        const cJSON *items = cJSON_GetObjectItemCaseSensitive(car, "items");
        int n = cJSON_IsArray(items) ? cJSON_GetArraySize(items) : 0;
        if (n > CAR_MAX) n = CAR_MAX;
        if (n > 0) {
            out->car = psram_malloc((size_t)n * sizeof(car_item_t));
        }
        const cJSON *it;
        cJSON_ArrayForEach(it, items)
        {
            if (!out->car || out->car_count >= n) break;
            if (parse_item(it, &out->car[out->car_count])) out->car_count++;
        }
    }
    const cJSON *scr = cJSON_GetObjectItemCaseSensitive(j, "screen");
    out->rotation = 0;
    out->band_caption = true;
    snprintf(out->battery_icon, sizeof(out->battery_icon), "low");
    if (cJSON_IsObject(scr)) {
        out->rotation = (int)get_num(scr, "rotation", 0);
        copy_str(scr, "name", out->name, sizeof(out->name));
        copy_str(scr, "battery_icon", out->battery_icon, sizeof(out->battery_icon));
        copy_str(scr, "refresh_time", out->refresh_time, sizeof(out->refresh_time));
        out->band_date = cJSON_IsTrue(cJSON_GetObjectItemCaseSensitive(scr, "show_date"));
        out->band_caption = !cJSON_IsFalse(cJSON_GetObjectItemCaseSensitive(scr, "show_caption"));
        const cJSON *wx = cJSON_GetObjectItemCaseSensitive(scr, "weather");
        if (cJSON_IsObject(wx)) {
            out->wx_enabled = true;
            out->wx_lat_e4 = (int32_t)(get_num(wx, "lat", 0) * 1e4);
            out->wx_lon_e4 = (int32_t)(get_num(wx, "lon", 0) * 1e4);
        }
    }
    const cJSON *tz = cJSON_GetObjectItemCaseSensitive(j, "tz");
    out->tz_offset = 3600;
    if (cJSON_IsObject(tz)) {
        out->tz_offset = (int32_t)get_num(tz, "offset", 3600);
        out->tz_next = (int64_t)get_num(tz, "next", 0);
        out->tz_next_offset = (int32_t)get_num(tz, "next_offset", out->tz_offset);
    }
    out->sd_format = (int64_t)get_num(j, "sd_format", 0);
    const cJSON *ota = cJSON_GetObjectItemCaseSensitive(j, "ota");
    if (cJSON_IsObject(ota)) {
        out->ota_code = (int)get_num(ota, "code", 0);
        copy_str(ota, "url", out->ota_url, sizeof(out->ota_url));
        out->ota = out->ota_code > TK_FW_CODE && out->ota_url[0];
    }
    cJSON_Delete(j);
    return API_OK;
}

api_result_t api_ack(const tk_settings_t *s, const char *image_id, const char *key)
{
    char body[256];
    snprintf(body, sizeof(body), "{\"id\":\"%s\",\"key\":\"%s\",\"image\":\"%s\",\"show_key\":\"%s\"}", s->id,
             s->key, image_id, key);
    char *resp = NULL;
    int st = post_json(s, "device_ack", body, &resp, 4096);
    free(resp);
    return st == 200 ? API_OK : (st < 0 ? API_ERR_NET : API_ERR_PROTO);
}

api_result_t api_reset(const tk_settings_t *s)
{
    char body[128];
    snprintf(body, sizeof(body), "{\"id\":\"%s\",\"key\":\"%s\"}", s->id, s->key);
    char *resp = NULL;
    int st = post_json(s, "device_reset", body, &resp, 4096);
    free(resp);
    return st == 200 ? API_OK : (st < 0 ? API_ERR_NET : API_ERR_PROTO);
}

api_result_t api_download(const tk_settings_t *s, const char *image_id, char variant, uint8_t *buf, int zsize,
                          uint32_t crc)
{
    char url[300];
    build_url(s, "device_image", url, sizeof(url));
    size_t l = strlen(url);
    snprintf(url + l, sizeof(url) - l, "&img=%s&v=%c&id=%s&k=%s", image_id, variant, s->id, s->key);
    esp_http_client_handle_t c = open_client(url, HTTP_METHOD_GET, s);
    if (!c) {
        return API_ERR_NET;
    }
    api_result_t res = API_ERR_NET;
    if (esp_http_client_open(c, 0) == ESP_OK) {
        int64_t len = esp_http_client_fetch_headers(c);
        int st = esp_http_client_get_status_code(c);
        if (st != 200) {
            ESP_LOGW(TAG, "photo %s : HTTP %d", image_id, st);
            res = API_ERR_PROTO;
        } else {
            int total = 0, r;
            while (total < zsize && (r = esp_http_client_read(c, (char *)buf + total, zsize - total)) > 0) {
                total += r;
            }
            if (total != zsize) {
                ESP_LOGW(TAG, "photo incomplète : %d/%d octets (annoncé %lld)", total, zsize, (long long)len);
                res = API_ERR_NET;
            } else if (tk_crc32(buf, (size_t)zsize) != crc) {
                ESP_LOGW(TAG, "CRC de la photo %s invalide", image_id);
                res = API_ERR_PROTO;
            } else {
                res = API_OK;
            }
        }
        esp_http_client_close(c);
    }
    esp_http_client_cleanup(c);
    return res;
}
