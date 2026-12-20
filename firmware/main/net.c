// net.c — WiFi station.
//
// Économie d'énergie : le canal et le BSSID du dernier point d'accès sont
// gardés en mémoire RTC (conservée pendant le sommeil profond). La connexion
// suivante saute le balayage complet des canaux, ce qui raccourcit le réveil.

#include "net.h"

#include <stdio.h>
#include <string.h>

#include "esp_event.h"
#include "esp_log.h"
#include "esp_netif.h"
#include "esp_wifi.h"
#include "freertos/FreeRTOS.h"
#include "freertos/event_groups.h"

static const char *TAG = "net";

#define BIT_GOT_IP BIT0
#define BIT_FAIL BIT1

static EventGroupHandle_t s_events;
static bool s_inited;
static bool s_started;
static volatile int s_last_reason;
static volatile int s_retries;
static int s_max_retries = 3;

typedef struct {
    uint32_t magic;
    uint8_t bssid[6];
    uint8_t channel;
    char ssid[33];
} fast_hint_t;

RTC_DATA_ATTR static fast_hint_t s_hint;
#define HINT_MAGIC 0x54494E54u

static void on_event(void *arg, esp_event_base_t base, int32_t id, void *data)
{
    if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) {
        wifi_event_sta_disconnected_t *d = data;
        s_last_reason = d->reason;
        ESP_LOGW(TAG, "déconnecté, raison %d", d->reason);
        if (s_retries < s_max_retries) {
            s_retries++;
            esp_wifi_connect();
        } else {
            xEventGroupSetBits(s_events, BIT_FAIL);
        }
    } else if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
        xEventGroupSetBits(s_events, BIT_GOT_IP);
    }
}

esp_err_t net_init(void)
{
    if (s_inited) {
        return ESP_OK;
    }
    s_events = xEventGroupCreate();
    ESP_ERROR_CHECK(esp_netif_init());
    esp_err_t err = esp_event_loop_create_default();
    if (err != ESP_OK && err != ESP_ERR_INVALID_STATE) {
        return err;
    }
    esp_netif_create_default_wifi_sta();
    wifi_init_config_t cfg = WIFI_INIT_CONFIG_DEFAULT();
    ESP_ERROR_CHECK(esp_wifi_init(&cfg));
    esp_wifi_set_storage(WIFI_STORAGE_RAM);  // les identifiants sont gérés par store.c
    esp_event_handler_instance_register(WIFI_EVENT, WIFI_EVENT_STA_DISCONNECTED, on_event, NULL, NULL);
    esp_event_handler_instance_register(IP_EVENT, IP_EVENT_STA_GOT_IP, on_event, NULL, NULL);
    ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_STA));
    s_inited = true;
    return ESP_OK;
}

static void ensure_started(void)
{
    if (!s_started) {
        ESP_ERROR_CHECK(esp_wifi_start());
        s_started = true;
    }
}

static net_result_t try_connect(const char *ssid, const char *pass, int timeout_ms, bool use_hint)
{
    wifi_config_t wc = {0};
    strncpy((char *)wc.sta.ssid, ssid, sizeof(wc.sta.ssid) - 1);
    strncpy((char *)wc.sta.password, pass, sizeof(wc.sta.password) - 1);
    wc.sta.threshold.authmode = pass[0] ? WIFI_AUTH_WEP : WIFI_AUTH_OPEN;
    wc.sta.pmf_cfg.capable = true;
    wc.sta.scan_method = WIFI_FAST_SCAN;
    if (use_hint) {
        wc.sta.channel = s_hint.channel;
        memcpy(wc.sta.bssid, s_hint.bssid, 6);
        wc.sta.bssid_set = true;
    }
    esp_wifi_set_config(WIFI_IF_STA, &wc);
    xEventGroupClearBits(s_events, BIT_GOT_IP | BIT_FAIL);
    s_retries = 0;
    s_last_reason = 0;
    s_max_retries = use_hint ? 1 : 3;
    esp_wifi_connect();
    EventBits_t bits = xEventGroupWaitBits(s_events, BIT_GOT_IP | BIT_FAIL, pdFALSE, pdFALSE,
                                           pdMS_TO_TICKS(timeout_ms));
    if (bits & BIT_GOT_IP) {
        wifi_ap_record_t ap;
        if (esp_wifi_sta_get_ap_info(&ap) == ESP_OK) {
            s_hint.magic = HINT_MAGIC;
            memcpy(s_hint.bssid, ap.bssid, 6);
            s_hint.channel = ap.primary;
            strncpy(s_hint.ssid, ssid, sizeof(s_hint.ssid) - 1);
        }
        return NET_OK;
    }
    esp_wifi_disconnect();
    int r = s_last_reason;
    if (r == WIFI_REASON_NO_AP_FOUND || r == WIFI_REASON_BEACON_TIMEOUT) {
        return NET_ERR_NOT_FOUND;
    }
    if (r == WIFI_REASON_AUTH_FAIL || r == WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT ||
        r == WIFI_REASON_HANDSHAKE_TIMEOUT || r == WIFI_REASON_MIC_FAILURE ||
        r == WIFI_REASON_AUTH_EXPIRE) {
        return NET_ERR_AUTH;
    }
    return NET_ERR_TIMEOUT;
}

net_result_t net_connect(const char *ssid, const char *pass, int timeout_ms)
{
    if (net_init() != ESP_OK) {
        return NET_ERR_TIMEOUT;
    }
    ensure_started();
    bool hint_ok = s_hint.magic == HINT_MAGIC && strcmp(s_hint.ssid, ssid) == 0 && s_hint.channel;
    if (hint_ok) {
        net_result_t r = try_connect(ssid, pass, 6000, true);
        if (r == NET_OK) {
            return r;
        }
        ESP_LOGW(TAG, "connexion rapide échouée, balayage complet");
        s_hint.magic = 0;
    }
    return try_connect(ssid, pass, timeout_ms, false);
}

int net_rssi(void)
{
    wifi_ap_record_t ap;
    if (esp_wifi_sta_get_ap_info(&ap) == ESP_OK) {
        return ap.rssi;
    }
    return 0;
}

void net_scan_json(char *out, size_t len)
{
    snprintf(out, len, "[]");
    if (net_init() != ESP_OK) {
        return;
    }
    ensure_started();
    wifi_scan_config_t sc = {.show_hidden = false};
    if (esp_wifi_scan_start(&sc, true) != ESP_OK) {
        return;
    }
    uint16_t n = 20;
    wifi_ap_record_t recs[20];
    if (esp_wifi_scan_get_ap_records(&n, recs) != ESP_OK) {
        return;
    }
    size_t pos = 0;
    pos += (size_t)snprintf(out + pos, len - pos, "[");
    int count = 0;
    for (int i = 0; i < n; i++) {
        const char *s = (const char *)recs[i].ssid;
        if (!s[0]) continue;
        bool dup = false;  // un même réseau peut apparaître sur plusieurs bornes
        for (int j = 0; j < i; j++) {
            if (strcmp(s, (const char *)recs[j].ssid) == 0) {
                dup = true;
                break;
            }
        }
        if (dup) continue;
        char esc[70];
        size_t e = 0;
        for (const char *c = s; *c && e < sizeof(esc) - 3; c++) {
            if (*c == '"' || *c == '\\') esc[e++] = '\\';
            if ((unsigned char)*c >= 0x20) esc[e++] = *c;
        }
        esc[e] = 0;
        char item[100];
        int il = snprintf(item, sizeof(item), "%s{\"s\":\"%s\",\"r\":%d,\"a\":%d}", count ? "," : "", esc,
                          recs[i].rssi, recs[i].authmode != WIFI_AUTH_OPEN ? 1 : 0);
        if (il < 0 || pos + (size_t)il + 2 >= len) break;
        memcpy(out + pos, item, (size_t)il);
        pos += (size_t)il;
        count++;
    }
    snprintf(out + pos, len - pos, "]");
}

void net_stop(void)
{
    if (s_started) {
        esp_wifi_disconnect();
        esp_wifi_stop();
        s_started = false;
    }
}
