// ble_prov.c — serveur GATT NimBLE pour l'appairage depuis l'appli.
// Structure calquée sur l'exemple officiel ESP-IDF examples/bluetooth/nimble/bleprph.

#include "ble_prov.h"
#include "board.h"

#include <stdio.h>
#include <string.h>

#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "host/ble_hs.h"
#include "host/util/util.h"
#include "nimble/nimble_port.h"
#include "nimble/nimble_port_freertos.h"
#include "services/gap/ble_svc_gap.h"
#include "services/gatt/ble_svc_gatt.h"

static const char *TAG = "ble";

// UUID 128 bits (octets dans l'ordre little-endian attendu par NimBLE)
#define TK_UUID(n) BLE_UUID128_INIT(0x10, 0x9d, 0x8e, 0x4b, 0x7c, 0x2a, 0x3d, 0x9f, 0x6b, 0x4e, 0x1a, 0x5c, n, 0x00, 0x1e, 0x7e)
static const ble_uuid128_t UUID_SVC = TK_UUID(0x01);
static const ble_uuid128_t UUID_INFO = TK_UUID(0x02);
static const ble_uuid128_t UUID_WIFI = TK_UUID(0x03);
static const ble_uuid128_t UUID_CONFIG = TK_UUID(0x04);
static const ble_uuid128_t UUID_STATUS = TK_UUID(0x05);

#define CFG_MAX 1024
static char s_name[32];
static char s_info[256];
static char s_wifi[512];
static char s_status[256];
static char s_cfg_buf[CFG_MAX];
static size_t s_cfg_len;
static char s_cfg_done[CFG_MAX];
static SemaphoreHandle_t s_cfg_sem;
static SemaphoreHandle_t s_lock;
static uint16_t s_status_handle;
static uint8_t s_own_addr_type;
static bool s_running;

static int append_str(struct os_mbuf *om, const char *s)
{
    return os_mbuf_append(om, s, strlen(s)) == 0 ? 0 : BLE_ATT_ERR_INSUFFICIENT_RES;
}

static int on_access(uint16_t conn, uint16_t attr, struct ble_gatt_access_ctxt *ctxt, void *arg)
{
    const ble_uuid_t *uuid = ctxt->chr->uuid;
    if (ctxt->op == BLE_GATT_ACCESS_OP_READ_CHR) {
        int rc;
        xSemaphoreTake(s_lock, portMAX_DELAY);
        if (ble_uuid_cmp(uuid, &UUID_INFO.u) == 0) {
            rc = append_str(ctxt->om, s_info);
        } else if (ble_uuid_cmp(uuid, &UUID_WIFI.u) == 0) {
            rc = append_str(ctxt->om, s_wifi);
        } else if (ble_uuid_cmp(uuid, &UUID_STATUS.u) == 0) {
            rc = append_str(ctxt->om, s_status);
        } else {
            rc = BLE_ATT_ERR_UNLIKELY;
        }
        xSemaphoreGive(s_lock);
        return rc;
    }
    if (ctxt->op == BLE_GATT_ACCESS_OP_WRITE_CHR && ble_uuid_cmp(uuid, &UUID_CONFIG.u) == 0) {
        uint16_t len = OS_MBUF_PKTLEN(ctxt->om);
        if (len < 1) {
            return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
        }
        uint8_t chunk[520];
        if (len > sizeof(chunk)) {
            return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
        }
        uint16_t got = 0;
        ble_hs_mbuf_to_flat(ctxt->om, chunk, sizeof(chunk), &got);
        uint8_t flags = chunk[0];
        if (flags & 0x01) {
            s_cfg_len = 0;  // premier morceau : on repart de zéro
        }
        size_t n = (size_t)got - 1;
        if (s_cfg_len + n >= CFG_MAX) {
            s_cfg_len = 0;
            return BLE_ATT_ERR_INVALID_ATTR_VALUE_LEN;
        }
        memcpy(s_cfg_buf + s_cfg_len, chunk + 1, n);
        s_cfg_len += n;
        if (flags & 0x02) {
            xSemaphoreTake(s_lock, portMAX_DELAY);
            memcpy(s_cfg_done, s_cfg_buf, s_cfg_len);
            s_cfg_done[s_cfg_len] = 0;
            // efface un éventuel échec précédent : l'appli ne doit pas le relire
            snprintf(s_status, sizeof(s_status), "{\"st\":\"received\"}");
            xSemaphoreGive(s_lock);
            s_cfg_len = 0;
            xSemaphoreGive(s_cfg_sem);
        }
        return 0;
    }
    return BLE_ATT_ERR_UNLIKELY;
}

static const struct ble_gatt_svc_def s_svcs[] = {
    {
        .type = BLE_GATT_SVC_TYPE_PRIMARY,
        .uuid = &UUID_SVC.u,
        .characteristics = (struct ble_gatt_chr_def[]){
            {.uuid = &UUID_INFO.u, .access_cb = on_access, .flags = BLE_GATT_CHR_F_READ},
            {.uuid = &UUID_WIFI.u, .access_cb = on_access, .flags = BLE_GATT_CHR_F_READ},
            {.uuid = &UUID_CONFIG.u, .access_cb = on_access, .flags = BLE_GATT_CHR_F_WRITE},
            {.uuid = &UUID_STATUS.u,
             .access_cb = on_access,
             .val_handle = &s_status_handle,
             .flags = BLE_GATT_CHR_F_READ | BLE_GATT_CHR_F_NOTIFY},
            {0},
        },
    },
    {0},
};

static int on_gap(struct ble_gap_event *event, void *arg);

static void advertise(void)
{
    struct ble_hs_adv_fields fields = {0};
    fields.flags = BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP;
    fields.name = (uint8_t *)s_name;
    fields.name_len = (uint8_t)strlen(s_name);
    fields.name_is_complete = 1;
    int rc = ble_gap_adv_set_fields(&fields);
    if (rc != 0) {
        ESP_LOGE(TAG, "adv fields %d", rc);
        return;
    }
    // L'UUID 128 bits ne tient pas avec le nom : il va dans la réponse au scan
    struct ble_hs_adv_fields rsp = {0};
    rsp.uuids128 = (ble_uuid128_t *)&UUID_SVC;
    rsp.num_uuids128 = 1;
    rsp.uuids128_is_complete = 1;
    ble_gap_adv_rsp_set_fields(&rsp);

    struct ble_gap_adv_params params = {0};
    params.conn_mode = BLE_GAP_CONN_MODE_UND;
    params.disc_mode = BLE_GAP_DISC_MODE_GEN;
    rc = ble_gap_adv_start(s_own_addr_type, NULL, BLE_HS_FOREVER, &params, on_gap, NULL);
    if (rc != 0 && rc != BLE_HS_EALREADY) {
        ESP_LOGE(TAG, "adv start %d", rc);
    }
}

static int on_gap(struct ble_gap_event *event, void *arg)
{
    switch (event->type) {
    case BLE_GAP_EVENT_CONNECT:
        ESP_LOGI(TAG, "connexion %s", event->connect.status == 0 ? "établie" : "échouée");
        if (event->connect.status != 0) {
            advertise();
        } else {
            // Le téléphone vient de se connecter : double bip pour confirmer
            // qu'il s'agit bien de ce cadre (pas de code à recopier).
            board_beep(2600, 50);
            vTaskDelay(pdMS_TO_TICKS(70));
            board_beep(3200, 70);
        }
        break;
    case BLE_GAP_EVENT_DISCONNECT:
        ESP_LOGI(TAG, "déconnexion");
        if (s_running) {
            advertise();
        }
        break;
    case BLE_GAP_EVENT_ADV_COMPLETE:
        if (s_running) {
            advertise();
        }
        break;
    default:
        break;
    }
    return 0;
}

static void on_sync(void)
{
    ble_hs_util_ensure_addr(0);
    ble_hs_id_infer_auto(0, &s_own_addr_type);
    advertise();
}

static void on_reset(int reason)
{
    ESP_LOGW(TAG, "reset de la pile BLE (%d)", reason);
}

static void host_task(void *param)
{
    nimble_port_run();
    nimble_port_freertos_deinit();
}

bool ble_prov_start(const char *device_name, const char *info_json, const char *wifi_json)
{
    if (!s_lock) {
        s_lock = xSemaphoreCreateMutex();
        s_cfg_sem = xSemaphoreCreateBinary();
    }
    snprintf(s_name, sizeof(s_name), "%s", device_name);
    snprintf(s_info, sizeof(s_info), "%s", info_json);
    snprintf(s_wifi, sizeof(s_wifi), "%s", wifi_json);
    snprintf(s_status, sizeof(s_status), "{\"st\":\"waiting\"}");

    if (nimble_port_init() != ESP_OK) {
        ESP_LOGE(TAG, "nimble_port_init a échoué");
        return false;
    }
    ble_hs_cfg.sync_cb = on_sync;
    ble_hs_cfg.reset_cb = on_reset;
    ble_svc_gap_init();
    ble_svc_gatt_init();
    if (ble_gatts_count_cfg(s_svcs) != 0 || ble_gatts_add_svcs(s_svcs) != 0) {
        ESP_LOGE(TAG, "enregistrement du service GATT impossible");
        return false;
    }
    ble_svc_gap_device_name_set(s_name);
    s_running = true;
    nimble_port_freertos_init(host_task);
    ESP_LOGI(TAG, "annonce BLE : %s", s_name);
    return true;
}

void ble_prov_set_status(const char *status_json)
{
    xSemaphoreTake(s_lock, portMAX_DELAY);
    snprintf(s_status, sizeof(s_status), "%s", status_json);
    xSemaphoreGive(s_lock);
    if (s_running && s_status_handle) {
        ble_gatts_chr_updated(s_status_handle);  // notifie les clients abonnés
    }
    ESP_LOGI(TAG, "statut : %s", status_json);
}

bool ble_prov_wait_config(char *out, size_t len, int timeout_ms)
{
    if (xSemaphoreTake(s_cfg_sem, pdMS_TO_TICKS(timeout_ms)) != pdTRUE) {
        return false;
    }
    xSemaphoreTake(s_lock, portMAX_DELAY);
    snprintf(out, len, "%s", s_cfg_done);
    xSemaphoreGive(s_lock);
    return true;
}

void ble_prov_stop(void)
{
    if (!s_running) {
        return;
    }
    s_running = false;
    ble_gap_adv_stop();
    if (nimble_port_stop() == 0) {
        nimble_port_deinit();
    }
}
