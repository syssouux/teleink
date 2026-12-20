// weather.c — prévisions Open-Meteo (https://open-meteo.com, données CC BY 4.0).

#include "weather.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int weather_icon(int wmo)
{
    if (wmo <= 1) return 0;                      // ciel clair, peu nuageux
    if (wmo == 2) return 1;                      // éclaircies
    if (wmo == 3) return 2;                      // couvert
    if (wmo == 45 || wmo == 48) return 3;        // brouillard
    if (wmo >= 51 && wmo <= 57) return 4;        // bruine
    if ((wmo >= 61 && wmo <= 67) || (wmo >= 80 && wmo <= 82)) return 5;  // pluie, averses
    if ((wmo >= 71 && wmo <= 77) || wmo == 85 || wmo == 86) return 6;    // neige
    if (wmo >= 95) return 7;                     // orage
    return 2;
}

bool weather_for_day(const tk_weather_t *w, int32_t lat_e4, int32_t lon_e4, int32_t ymd, int *code, int *tmin,
                     int *tmax)
{
    if (!w || w->fetched_at == 0 || w->lat_e4 != lat_e4 || w->lon_e4 != lon_e4) {
        return false;
    }
    for (int i = 0; i < w->n && i < WX_DAYS; i++) {
        if (w->ymd[i] == ymd) {
            *code = w->code[i];
            *tmin = w->tmin[i];
            *tmax = w->tmax[i];
            return true;
        }
    }
    return false;
}

#ifndef TK_HOST
#include "cJSON.h"
#include "esp_crt_bundle.h"
#include "esp_http_client.h"
#include "esp_log.h"
#include "nvs.h"
#include "version.h"

static const char *TAG = "meteo";
#define NS "teleink"
#define RESP_MAX 4096

void weather_load(tk_weather_t *w)
{
    memset(w, 0, sizeof(*w));
    nvs_handle_t h;
    if (nvs_open(NS, NVS_READONLY, &h) == ESP_OK) {
        size_t len = sizeof(*w);
        if (nvs_get_blob(h, "wx", w, &len) != ESP_OK || len != sizeof(*w)) {
            memset(w, 0, sizeof(*w));
        }
        nvs_close(h);
    }
}

static void weather_save(const tk_weather_t *w)
{
    nvs_handle_t h;
    if (nvs_open(NS, NVS_READWRITE, &h) == ESP_OK) {
        nvs_set_blob(h, "wx", w, sizeof(*w));
        nvs_commit(h);
        nvs_close(h);
    }
}

static int8_t clamp8(double v)
{
    long r = lround(v);
    return (int8_t)(r < -99 ? -99 : (r > 99 ? 99 : r));
}

bool weather_fetch(int32_t lat_e4, int32_t lon_e4, int64_t now, tk_weather_t *w)
{
    char url[256];
    snprintf(url, sizeof(url),
             "https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f"
             "&daily=weather_code,temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=%d",
             lat_e4 / 1e4, lon_e4 / 1e4, WX_DAYS);
    esp_http_client_config_t cfg = {
        .url = url,
        .timeout_ms = 10000,
        .crt_bundle_attach = esp_crt_bundle_attach,
        .user_agent = "TeleInk/" TK_FW_VERSION,
    };
    esp_http_client_handle_t c = esp_http_client_init(&cfg);
    if (!c) return false;
    char *resp = malloc(RESP_MAX);
    int total = 0;
    int st = -1;
    if (resp && esp_http_client_open(c, 0) == ESP_OK) {
        esp_http_client_fetch_headers(c);
        st = esp_http_client_get_status_code(c);
        int r;
        while (total < RESP_MAX - 1 && (r = esp_http_client_read(c, resp + total, RESP_MAX - 1 - total)) > 0) {
            total += r;
        }
        esp_http_client_close(c);
    }
    esp_http_client_cleanup(c);
    if (!resp || st != 200 || total <= 0) {
        ESP_LOGW(TAG, "prévisions indisponibles (HTTP %d)", st);
        free(resp);
        return false;
    }
    resp[total] = 0;
    cJSON *j = cJSON_Parse(resp);
    free(resp);
    const cJSON *daily = j ? cJSON_GetObjectItemCaseSensitive(j, "daily") : NULL;
    const cJSON *t = cJSON_GetObjectItemCaseSensitive(daily, "time");
    const cJSON *wc = cJSON_GetObjectItemCaseSensitive(daily, "weather_code");
    const cJSON *tx = cJSON_GetObjectItemCaseSensitive(daily, "temperature_2m_max");
    const cJSON *tn = cJSON_GetObjectItemCaseSensitive(daily, "temperature_2m_min");
    tk_weather_t nw = {.fetched_at = now, .lat_e4 = lat_e4, .lon_e4 = lon_e4};
    int n = cJSON_IsArray(t) ? cJSON_GetArraySize(t) : 0;
    for (int i = 0; i < n && nw.n < WX_DAYS; i++) {
        const cJSON *d = cJSON_GetArrayItem(t, i);
        const cJSON *c1 = cJSON_GetArrayItem(wc, i);
        const cJSON *c2 = cJSON_GetArrayItem(tx, i);
        const cJSON *c3 = cJSON_GetArrayItem(tn, i);
        int y, m, dd;
        if (!cJSON_IsString(d) || sscanf(d->valuestring, "%d-%d-%d", &y, &m, &dd) != 3 || !cJSON_IsNumber(c1) ||
            !cJSON_IsNumber(c2) || !cJSON_IsNumber(c3)) {
            continue;
        }
        nw.ymd[nw.n] = y * 10000 + m * 100 + dd;
        nw.code[nw.n] = (int8_t)c1->valueint;
        nw.tmax[nw.n] = clamp8(c2->valuedouble);
        nw.tmin[nw.n] = clamp8(c3->valuedouble);
        nw.n++;
    }
    cJSON_Delete(j);
    if (nw.n == 0) {
        ESP_LOGW(TAG, "réponse météo illisible");
        return false;
    }
    *w = nw;
    weather_save(w);
    ESP_LOGI(TAG, "prévisions mises à jour (%d jours)", nw.n);
    return true;
}
#endif
