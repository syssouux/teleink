// store.c — réglages persistants (NVS)

#include "store.h"
#include "server_url.h"

#include <stddef.h>
#include <stdio.h>
#include <string.h>

#include "esp_log.h"
#include "esp_random.h"
#include "nvs.h"
#include "nvs_flash.h"

static const char *TAG = "store";
#define NS "teleink"

esp_err_t store_init(void)
{
    esp_err_t err = nvs_flash_init();
    if (err == ESP_ERR_NVS_NO_FREE_PAGES || err == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        nvs_flash_erase();
        err = nvs_flash_init();
    }
    return err;
}

static void get_str(nvs_handle_t h, const char *k, char *out, size_t len)
{
    size_t l = len;
    if (nvs_get_str(h, k, out, &l) != ESP_OK) {
        out[0] = 0;
    }
}

static void gen_identity(tk_settings_t *s)
{
    // Base32 Crockford sans I, L, O, U : facile à dicter et à recopier
    static const char alphabet[] = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
    uint8_t rnd[16];
    esp_fill_random(rnd, sizeof(rnd));
    for (int i = 0; i < TK_ID_LEN; i++) {
        s->id[i] = alphabet[rnd[i] & 31];
    }
    s->id[TK_ID_LEN] = 0;
    esp_fill_random(rnd, sizeof(rnd));
    for (int i = 0; i < 16; i++) {
        sprintf(s->key + i * 2, "%02x", rnd[i]);
    }
    ESP_LOGI(TAG, "nouvelle identité : %s", s->id);
}

void store_load(tk_settings_t *s)
{
    memset(s, 0, sizeof(*s));
    s->rotation = 0;
    strcpy(s->battery_icon, "low");
    nvs_handle_t h;
    if (nvs_open(NS, NVS_READWRITE, &h) == ESP_OK) {
        get_str(h, "id", s->id, sizeof(s->id));
        get_str(h, "key", s->key, sizeof(s->key));
        get_str(h, "ssid", s->ssid, sizeof(s->ssid));
        get_str(h, "pass", s->pass, sizeof(s->pass));
        get_str(h, "server", s->server, sizeof(s->server));
        // Ancienne adresse Free en clair (http://<login>.free.fr) : HTTPS désormais
        if (server_url_upgrade(s->server, sizeof(s->server))) {
            nvs_set_str(h, "server", s->server);
            nvs_commit(h);
            ESP_LOGI(TAG, "serveur passé en HTTPS : %s", s->server);
        }
        get_str(h, "shown", s->shown_key, sizeof(s->shown_key));
        get_str(h, "name", s->name, sizeof(s->name));
        get_str(h, "baticon", s->battery_icon, sizeof(s->battery_icon));
        get_str(h, "rtime", s->refresh_time, sizeof(s->refresh_time));
        uint8_t reg = 0;
        nvs_get_u8(h, "reg", &reg);
        s->registered = reg != 0;
        uint32_t flags = 0;
        nvs_get_u32(h, "sflags", &flags);
        s->shown_flags = flags;
        int32_t rot = 0;
        nvs_get_i32(h, "rot", &rot);
        s->rotation = (int)rot;
        int32_t srot = 0;
        nvs_get_i32(h, "srot", &srot);
        s->shown_rot = (int)srot;
        uint8_t u = 1;
        nvs_get_u8(h, "car_en", &u);
        s->car_enabled = u != 0;
        u = 0;
        nvs_get_u8(h, "car_rnd", &u);
        s->car_random = u != 0;
        s->car_every = 1440;
        nvs_get_i32(h, "car_every", &s->car_every);
        nvs_get_i64(h, "car_last", &s->car_last);
        nvs_get_i64(h, "car_hold", &s->car_hold);
        u = 0;
        nvs_get_u8(h, "show_date", &u);
        s->show_date = u != 0;
        u = 1;
        nvs_get_u8(h, "show_cap", &u);
        s->show_caption = u != 0;
        u = 0;
        nvs_get_u8(h, "wx_en", &u);
        s->wx_enabled = u != 0;
        nvs_get_i32(h, "wx_lat", &s->wx_lat_e4);
        nvs_get_i32(h, "wx_lon", &s->wx_lon_e4);
        nvs_get_u32(h, "sband", &s->shown_band);
        s->tz_offset = 3600;
        nvs_get_i32(h, "tz_off", &s->tz_offset);
        nvs_get_i64(h, "tz_next", &s->tz_next);
        nvs_get_i32(h, "tz_noff", &s->tz_next_offset);
        nvs_get_i8(h, "sd_st", &s->sd_state);
        nvs_get_i64(h, "sd_fmt", &s->sd_format_done);
        nvs_close(h);
    }
    if (!s->battery_icon[0]) {
        strcpy(s->battery_icon, "low");
    }
}

bool store_has_identity(const tk_settings_t *s)
{
    return strlen(s->id) == TK_ID_LEN && strlen(s->key) == 32;
}

void store_ensure_identity(tk_settings_t *s)
{
    if (!store_has_identity(s)) {
        gen_identity(s);
        store_save(s);
    }
}

void store_save(const tk_settings_t *s)
{
    nvs_handle_t h;
    if (nvs_open(NS, NVS_READWRITE, &h) != ESP_OK) {
        ESP_LOGE(TAG, "NVS indisponible");
        return;
    }
    nvs_set_str(h, "id", s->id);
    nvs_set_str(h, "key", s->key);
    nvs_set_str(h, "ssid", s->ssid);
    nvs_set_str(h, "pass", s->pass);
    nvs_set_str(h, "server", s->server);
    nvs_set_str(h, "shown", s->shown_key);
    nvs_set_str(h, "name", s->name);
    nvs_set_str(h, "baticon", s->battery_icon);
    nvs_set_str(h, "rtime", s->refresh_time);
    nvs_set_u8(h, "reg", s->registered ? 1 : 0);
    nvs_set_u32(h, "sflags", s->shown_flags);
    nvs_set_i32(h, "rot", s->rotation);
    nvs_set_i32(h, "srot", s->shown_rot);
    nvs_set_u8(h, "car_en", s->car_enabled ? 1 : 0);
    nvs_set_u8(h, "car_rnd", s->car_random ? 1 : 0);
    nvs_set_i32(h, "car_every", s->car_every);
    nvs_set_i64(h, "car_last", s->car_last);
    nvs_set_i64(h, "car_hold", s->car_hold);
    nvs_set_u8(h, "show_date", s->show_date ? 1 : 0);
    nvs_set_u8(h, "show_cap", s->show_caption ? 1 : 0);
    nvs_set_u8(h, "wx_en", s->wx_enabled ? 1 : 0);
    nvs_set_i32(h, "wx_lat", s->wx_lat_e4);
    nvs_set_i32(h, "wx_lon", s->wx_lon_e4);
    nvs_set_u32(h, "sband", s->shown_band);
    nvs_set_i32(h, "tz_off", s->tz_offset);
    nvs_set_i64(h, "tz_next", s->tz_next);
    nvs_set_i32(h, "tz_noff", s->tz_next_offset);
    nvs_set_i8(h, "sd_st", s->sd_state);
    nvs_set_i64(h, "sd_fmt", s->sd_format_done);
    nvs_commit(h);
    nvs_close(h);
}


bool store_provisioned(const tk_settings_t *s)
{
    return store_has_identity(s) && s->ssid[0] && s->server[0] && s->registered;
}

int32_t store_tz_offset(const tk_settings_t *s, int64_t now)
{
    return (s->tz_next > 0 && now >= s->tz_next) ? s->tz_next_offset : s->tz_offset;
}

void store_erase(void)
{
    nvs_flash_erase();  // dé-initialise la partition puis l'efface
}
