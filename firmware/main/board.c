// board.c — périphériques de la carte E1004 : LED, buzzer, boutons, I2C (RTC,
// chargeur), mesure batterie et mise en sommeil profond.
//
// La table tension -> pourcentage et la lecture du chargeur SY6974B reprennent
// les valeurs mesurées par aitjcize/esp32-photoframe (licence MIT).

#include "board.h"

#include <string.h>
#include <sys/time.h>
#include <time.h>

#include "driver/gpio.h"
#include "driver/i2c_master.h"
#include "driver/spi_master.h"
#include "driver/rtc_io.h"
#include "esp_adc/adc_cali.h"
#include "esp_adc/adc_cali_scheme.h"
#include "esp_adc/adc_oneshot.h"
#include "esp_log.h"
#include "esp_rom_sys.h"
#include "esp_sleep.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

static const char *TAG = "board";

static i2c_master_bus_handle_t s_i2c_bus;
static i2c_master_dev_handle_t s_rtc_dev;
static i2c_master_dev_handle_t s_chg_dev;

// ---------------------------------------------------------------------------
// Broches de base
// ---------------------------------------------------------------------------

static void out_pin(gpio_num_t pin, int level)
{
    gpio_hold_dis(pin);
    gpio_set_level(pin, level);
    gpio_config_t c = {
        .pin_bit_mask = 1ULL << pin,
        .mode = GPIO_MODE_OUTPUT,
    };
    gpio_config(&c);
    gpio_set_level(pin, level);
}

void board_init_early(void)
{
    // Libère les maintiens de niveau posés avant le sommeil précédent.
    gpio_deep_sleep_hold_dis();

    out_pin(PIN_POWER_EN, 1);
    out_pin(PIN_LED, 0);
    out_pin(PIN_BUZZER, 0);
    out_pin(PIN_BAT_EN, 0);
    // microSD hors tension et CS à 0 pour ne pas l'alimenter par ses diodes ESD.
    out_pin(PIN_SD_PWR, 0);
    out_pin(PIN_SD_CS, 0);

    // Les boutons repassent en GPIO numériques (ils étaient en RTC IO pendant le sommeil).
    const gpio_num_t keys[] = {PIN_KEY_REFRESH, PIN_KEY_RIGHT, PIN_KEY_LEFT};
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
        if (rtc_gpio_is_valid_gpio(keys[i])) {
            rtc_gpio_deinit(keys[i]);
        }
    }
    gpio_config_t in = {
        .pin_bit_mask = KEYS_MASK,
        .mode = GPIO_MODE_INPUT,
        .pull_up_en = GPIO_PULLUP_ENABLE,
    };
    gpio_config(&in);
}

esp_err_t board_spi_bus(void)
{
    static bool ready;
    if (ready) {
        return ESP_OK;
    }
    spi_bus_config_t bus = {
        .mosi_io_num = PIN_EPD_MOSI,
        .miso_io_num = PIN_SPI_MISO,
        .sclk_io_num = PIN_EPD_SCK,
        .quadwp_io_num = -1,
        .quadhd_io_num = -1,
        .max_transfer_sz = 4096,
    };
    esp_err_t err = spi_bus_initialize(BOARD_SPI_HOST, &bus, SPI_DMA_CH_AUTO);
    if (err == ESP_OK || err == ESP_ERR_INVALID_STATE) {
        ready = true;
        return ESP_OK;
    }
    ESP_LOGE(TAG, "bus SPI : %s", esp_err_to_name(err));
    return err;
}

void board_sd_power(bool on)
{
    gpio_hold_dis(PIN_SD_PWR);
    gpio_hold_dis(PIN_SD_CS);
    if (on) {
        gpio_set_level(PIN_SD_CS, 1);
        gpio_set_level(PIN_SD_PWR, 1);
    } else {
        // CS à 0 avant de couper : la carte ne doit pas être alimentée par ses diodes
        out_pin(PIN_SD_CS, 0);
        gpio_set_level(PIN_SD_PWR, 0);
    }
}

void board_led(bool on)
{
    gpio_set_level(PIN_LED, on ? 1 : 0);
}

void board_beep(int freq_hz, int ms)
{
    if (freq_hz <= 0 || ms <= 0) {
        return;
    }
    // Buzzer piloté par simple bascule : suffisant pour un bip de confirmation.
    const uint32_t half_us = 500000U / (uint32_t)freq_hz;
    const uint32_t cycles = (uint32_t)ms * 1000U / (half_us * 2U);
    for (uint32_t i = 0; i < cycles; i++) {
        gpio_set_level(PIN_BUZZER, 1);
        esp_rom_delay_us(half_us);
        gpio_set_level(PIN_BUZZER, 0);
        esp_rom_delay_us(half_us);
        if ((i & 0x3F) == 0) {
            vTaskDelay(0);  // laisse respirer l'ordonnanceur
        }
    }
}

uint64_t board_keys_down_mask(void)
{
    uint64_t m = 0;
    if (gpio_get_level(PIN_KEY_REFRESH) == 0) m |= 1ULL << PIN_KEY_REFRESH;
    if (gpio_get_level(PIN_KEY_RIGHT) == 0) m |= 1ULL << PIN_KEY_RIGHT;
    if (gpio_get_level(PIN_KEY_LEFT) == 0) m |= 1ULL << PIN_KEY_LEFT;
    return m;
}

bool board_any_key_down(void)
{
    return board_keys_down_mask() != 0;
}

// ---------------------------------------------------------------------------
// I2C : RTC PCF8563 et chargeur SY6974B
// ---------------------------------------------------------------------------

esp_err_t board_i2c_init(void)
{
    if (s_i2c_bus) {
        return ESP_OK;
    }
    i2c_master_bus_config_t bus = {
        .i2c_port = 0,
        .sda_io_num = PIN_I2C_SDA,
        .scl_io_num = PIN_I2C_SCL,
        .clk_source = I2C_CLK_SRC_DEFAULT,
        .glitch_ignore_cnt = 7,
        .flags.enable_internal_pullup = true,
    };
    esp_err_t err = i2c_new_master_bus(&bus, &s_i2c_bus);
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "I2C: %s", esp_err_to_name(err));
        return err;
    }
    i2c_device_config_t rtc = {
        .dev_addr_length = I2C_ADDR_BIT_LEN_7,
        .device_address = I2C_ADDR_RTC,
        .scl_speed_hz = 100000,
    };
    i2c_master_bus_add_device(s_i2c_bus, &rtc, &s_rtc_dev);
    i2c_device_config_t chg = {
        .dev_addr_length = I2C_ADDR_BIT_LEN_7,
        .device_address = I2C_ADDR_CHG,
        .scl_speed_hz = 100000,
    };
    i2c_master_bus_add_device(s_i2c_bus, &chg, &s_chg_dev);
    return ESP_OK;
}

static esp_err_t reg_read(i2c_master_dev_handle_t dev, uint8_t reg, uint8_t *buf, size_t len)
{
    if (!dev) {
        return ESP_ERR_INVALID_STATE;
    }
    return i2c_master_transmit_receive(dev, &reg, 1, buf, len, 100);
}

static esp_err_t reg_write(i2c_master_dev_handle_t dev, uint8_t reg, const uint8_t *buf, size_t len)
{
    if (!dev || len > 15) {
        return ESP_ERR_INVALID_ARG;
    }
    uint8_t tmp[16];
    tmp[0] = reg;
    memcpy(tmp + 1, buf, len);
    return i2c_master_transmit(dev, tmp, len + 1, 100);
}

static uint8_t bcd2bin(uint8_t v) { return (uint8_t)((v >> 4) * 10 + (v & 0x0F)); }
static uint8_t bin2bcd(uint8_t v) { return (uint8_t)(((v / 10) << 4) | (v % 10)); }

// Conversion date civile UTC <-> epoch sans dépendre du fuseau (algorithme de H. Hinnant).
static int64_t days_from_civil(int y, unsigned m, unsigned d)
{
    y -= m <= 2;
    const int era = (y >= 0 ? y : y - 399) / 400;
    const unsigned yoe = (unsigned)(y - era * 400);
    const unsigned doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    const unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return (int64_t)era * 146097 + (int64_t)doe - 719468;
}

static void civil_from_days(int64_t z, int *y, unsigned *m, unsigned *d)
{
    z += 719468;
    const int64_t era = (z >= 0 ? z : z - 146096) / 146097;
    const unsigned doe = (unsigned)(z - era * 146097);
    const unsigned yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    const int64_t yy = (int64_t)yoe + era * 400;
    const unsigned doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    const unsigned mp = (5 * doy + 2) / 153;
    *d = doy - (153 * mp + 2) / 5 + 1;
    *m = mp + (mp < 10 ? 3 : -9);
    *y = (int)(yy + (*m <= 2));
}

bool board_rtc_get(int64_t *epoch)
{
    uint8_t r[7];
    if (reg_read(s_rtc_dev, 0x02, r, sizeof(r)) != ESP_OK) {
        return false;
    }
    if (r[0] & 0x80) {
        // Bit VL : l'horloge a manqué d'alimentation, l'heure n'est pas fiable.
        return false;
    }
    int sec = bcd2bin(r[0] & 0x7F);
    int min = bcd2bin(r[1] & 0x7F);
    int hour = bcd2bin(r[2] & 0x3F);
    unsigned day = bcd2bin(r[3] & 0x3F);
    unsigned month = bcd2bin(r[5] & 0x1F);
    int year = 2000 + bcd2bin(r[6]) + ((r[5] & 0x80) ? 100 : 0);
    if (month < 1 || month > 12 || day < 1 || day > 31 || year < 2024) {
        return false;
    }
    *epoch = days_from_civil(year, month, day) * 86400 + hour * 3600 + min * 60 + sec;
    return true;
}

bool board_rtc_set(int64_t epoch)
{
    if (epoch < 1700000000) {
        return false;
    }
    int64_t days = epoch / 86400;
    int64_t rem = epoch % 86400;
    int y;
    unsigned m, d;
    civil_from_days(days, &y, &m, &d);
    int wday = (int)((days + 4) % 7);  // 1970-01-01 était un jeudi
    uint8_t ctrl = 0x00;               // horloge en marche
    reg_write(s_rtc_dev, 0x00, &ctrl, 1);
    uint8_t r[7] = {
        bin2bcd((uint8_t)(rem % 60)),          // secondes (efface VL)
        bin2bcd((uint8_t)((rem / 60) % 60)),
        bin2bcd((uint8_t)(rem / 3600)),
        bin2bcd((uint8_t)d),
        (uint8_t)wday,
        (uint8_t)(bin2bcd((uint8_t)m) | (y >= 2100 ? 0x80 : 0x00)),
        bin2bcd((uint8_t)(y % 100)),
    };
    bool ok = reg_write(s_rtc_dev, 0x02, r, sizeof(r)) == ESP_OK;
    // Aligne aussi l'horloge système (utile pour les journaux)
    struct timeval tv = {.tv_sec = (time_t)epoch, .tv_usec = 0};
    settimeofday(&tv, NULL);
    return ok;
}

// ---------------------------------------------------------------------------
// Batterie et chargeur
// ---------------------------------------------------------------------------

static int battery_mv(void)
{
    adc_oneshot_unit_handle_t unit = NULL;
    adc_cali_handle_t cali = NULL;
    adc_unit_t unit_id;
    adc_channel_t chan;
    if (adc_oneshot_io_to_channel(BAT_ADC_GPIO, &unit_id, &chan) != ESP_OK) {
        return -1;
    }
    adc_oneshot_unit_init_cfg_t ucfg = {.unit_id = unit_id};
    if (adc_oneshot_new_unit(&ucfg, &unit) != ESP_OK) {
        return -1;
    }
    adc_oneshot_chan_cfg_t ccfg = {.bitwidth = ADC_BITWIDTH_DEFAULT, .atten = ADC_ATTEN_DB_12};
    adc_oneshot_config_channel(unit, chan, &ccfg);
    adc_cali_curve_fitting_config_t cc = {
        .unit_id = unit_id,
        .chan = chan,
        .atten = ADC_ATTEN_DB_12,
        .bitwidth = ADC_BITWIDTH_DEFAULT,
    };
    if (adc_cali_create_scheme_curve_fitting(&cc, &cali) != ESP_OK) {
        cali = NULL;
    }

    gpio_set_level(PIN_BAT_EN, 1);
    vTaskDelay(pdMS_TO_TICKS(10));
    int64_t sum = 0;
    int n = 0;
    for (int i = 0; i < 16; i++) {
        int raw;
        if (adc_oneshot_read(unit, chan, &raw) == ESP_OK) {
            sum += raw;
            n++;
        }
    }
    gpio_set_level(PIN_BAT_EN, 0);

    int mv = -1;
    if (n > 0) {
        int raw = (int)(sum / n);
        int pin_mv;
        if (cali && adc_cali_raw_to_voltage(cali, raw, &pin_mv) == ESP_OK) {
            mv = pin_mv * 2;  // pont diviseur 100k/100k
        } else {
            mv = raw * 3300 / 4095 * 2;
        }
    }
    if (cali) {
        adc_cali_delete_scheme_curve_fitting(cali);
    }
    adc_oneshot_del_unit(unit);
    return mv;
}

static int mv_to_pct(int mv)
{
    static const struct { int mv, pct; } t[] = {
        {4150, 100}, {3960, 90}, {3910, 80}, {3850, 70}, {3800, 60}, {3750, 50},
        {3680, 40},  {3580, 30}, {3490, 20}, {3410, 10}, {3300, 5},  {3270, 0},
    };
    const int n = (int)(sizeof(t) / sizeof(t[0]));
    if (mv < 0) return -1;
    if (mv >= t[0].mv) return 100;
    if (mv <= t[n - 1].mv) return 0;
    for (int i = 0; i < n - 1; i++) {
        if (mv >= t[i + 1].mv) {
            return t[i + 1].pct + (mv - t[i + 1].mv) * (t[i].pct - t[i + 1].pct) / (t[i].mv - t[i + 1].mv);
        }
    }
    return 0;
}

void board_read_power(power_status_t *out)
{
    memset(out, 0, sizeof(*out));
    out->mv = battery_mv();
    out->pct = mv_to_pct(out->mv);
    uint8_t stat = 0;
    if (reg_read(s_chg_dev, 0x08, &stat, 1) == ESP_OK) {
        // REG08 du SY6974B : bits[4:3] état de charge, bit 2 = alimentation présente
        int chrg = (stat >> 3) & 0x03;
        out->plugged = (stat & 0x04) != 0;
        out->charging = (chrg == 1 || chrg == 2);
        out->charge_done = (chrg == 3);
    }
    ESP_LOGI(TAG, "batterie %d mV (%d%%) usb=%d charge=%d", out->mv, out->pct, out->plugged, out->charging);
}

// ---------------------------------------------------------------------------
// Sommeil profond
// ---------------------------------------------------------------------------

void board_deep_sleep(int64_t seconds)
{
    board_led(false);
    gpio_set_level(PIN_BUZZER, 0);
    gpio_set_level(PIN_BAT_EN, 0);

    // Maintient les sorties à leur niveau pendant le sommeil (pas de broche flottante).
    gpio_hold_en(PIN_LED);
    gpio_hold_en(PIN_BUZZER);
    gpio_hold_en(PIN_BAT_EN);
    gpio_hold_en(PIN_SD_PWR);
    gpio_hold_en(PIN_SD_CS);
    gpio_deep_sleep_hold_en();

    // Réveil par n'importe quel bouton (actifs bas). Les tirages RTC assurent
    // un niveau haut stable même si la carte n'a pas de pull-up externe.
    const gpio_num_t keys[] = {PIN_KEY_REFRESH, PIN_KEY_RIGHT, PIN_KEY_LEFT};
    for (size_t i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
        rtc_gpio_init(keys[i]);
        rtc_gpio_set_direction(keys[i], RTC_GPIO_MODE_INPUT_ONLY);
        rtc_gpio_pullup_en(keys[i]);
        rtc_gpio_pulldown_dis(keys[i]);
    }
    esp_sleep_enable_ext1_wakeup(KEYS_MASK, ESP_EXT1_WAKEUP_ANY_LOW);
    esp_sleep_pd_config(ESP_PD_DOMAIN_RTC_PERIPH, ESP_PD_OPTION_ON);

    if (seconds > 0) {
        esp_sleep_enable_timer_wakeup((uint64_t)seconds * 1000000ULL);
    }
    ESP_LOGI(TAG, "sommeil profond %lld s", (long long)seconds);
    esp_deep_sleep_start();
}
