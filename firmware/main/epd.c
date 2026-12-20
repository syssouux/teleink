// epd.c — pilote du panneau E Ink Spectra 6 13,3" du reTerminal E1004.
//
// Séquence d'initialisation et découpage gauche/droite repris de
// aitjcize/esp32-photoframe, components/epaper_driver_ed2208_nca (licence MIT,
// Copyright (c) 2025 Wei-Ning Huang), elle-même issue de T133A01_Defines.h.
// Ces valeurs sont propres au contrôleur : ne pas les modifier sans test réel.

#include "epd.h"

#include <string.h>

#include "board.h"
#include "driver/gpio.h"
#include "driver/spi_master.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

static const char *TAG = "epd";
static spi_device_handle_t s_spi;
static bool s_bus_ready;

static const uint8_t PSR_V[] = {0xDF, 0x69};
static const uint8_t PWR_V[] = {0x0F, 0x00, 0x28, 0x2C, 0x28, 0x38};
static const uint8_t POF_V[] = {0x00};
static const uint8_t DRF_V[] = {0x01};
static const uint8_t CDI_V[] = {0x37};
static const uint8_t TRES_V[] = {0x04, 0xB0, 0x03, 0x20};
static const uint8_t CCSET_V[] = {0x01};
static const uint8_t PWS_V[] = {0x22};
static const uint8_t BTST_P_V[] = {0xD8, 0x18};
static const uint8_t BTST_N_V[] = {0xD8, 0x18};
static const uint8_t R74_V[] = {0xC0, 0x1C, 0x1C, 0xCC, 0xCC, 0xCC, 0x15, 0x15, 0x55};
static const uint8_t RF0_V[] = {0x49, 0x55, 0x13, 0x5D, 0x05, 0x10};
static const uint8_t R60_V[] = {0x03, 0x03};
static const uint8_t R86_V[] = {0x10};
static const uint8_t RB6_V[] = {0x07};
static const uint8_t RB7_V[] = {0x01};
static const uint8_t RB0_V[] = {0x01};
static const uint8_t RB1_V[] = {0x02};

static void tx(const uint8_t *data, size_t len)
{
    spi_transaction_t t = {.length = len * 8, .tx_buffer = data};
    spi_device_polling_transmit(s_spi, &t);
}

static void send(uint8_t cmd, const uint8_t *data, size_t len)
{
    gpio_set_level(PIN_EPD_DC, 0);
    tx(&cmd, 1);
    if (len) {
        gpio_set_level(PIN_EPD_DC, 1);
        tx(data, len);
    }
}

// Commande vers le contrôleur maître seul (moitié gauche)
static void cmd_master(uint8_t cmd, const uint8_t *data, size_t len)
{
    gpio_set_level(PIN_EPD_CS, 0);
    send(cmd, data, len);
    gpio_set_level(PIN_EPD_CS, 1);
}

// Commande vers les deux contrôleurs à la fois
static void cmd_both(uint8_t cmd, const uint8_t *data, size_t len)
{
    gpio_set_level(PIN_EPD_CS1, 0);
    gpio_set_level(PIN_EPD_CS, 0);
    send(cmd, data, len);
    gpio_set_level(PIN_EPD_CS, 1);
    gpio_set_level(PIN_EPD_CS1, 1);
    vTaskDelay(pdMS_TO_TICKS(10));
}

static void wait_busy(const char *what, int timeout_s)
{
    vTaskDelay(pdMS_TO_TICKS(10));
    int n = 0;
    while (gpio_get_level(PIN_EPD_BUSY) == 0) {  // BUSY actif bas
        vTaskDelay(pdMS_TO_TICKS(20));
        if (++n > timeout_s * 50) {
            ESP_LOGW(TAG, "BUSY trop long (%s)", what);
            return;
        }
    }
}

static esp_err_t bus_init(void)
{
    if (s_bus_ready) {
        return ESP_OK;
    }
    // Bus partagé avec la microSD (board.c) : MISO n'est utilisé que par la carte
    esp_err_t err = board_spi_bus();
    if (err != ESP_OK) {
        return err;
    }
    spi_device_interface_config_t dev = {
        .clock_speed_hz = 10 * 1000 * 1000,
        .mode = 0,
        .spics_io_num = -1,  // CS gérés à la main (deux puces)
        .queue_size = 4,
        .flags = SPI_DEVICE_HALFDUPLEX,
    };
    err = spi_bus_add_device(BOARD_SPI_HOST, &dev, &s_spi);
    if (err == ESP_OK) {
        s_bus_ready = true;
    }
    return err;
}

static void pins_on(void)
{
    const gpio_num_t outs[] = {PIN_EPD_CS, PIN_EPD_CS1, PIN_EPD_DC, PIN_EPD_RST, PIN_EPD_PWR};
    for (size_t i = 0; i < sizeof(outs) / sizeof(outs[0]); i++) {
        gpio_hold_dis(outs[i]);
    }
    gpio_set_level(PIN_EPD_CS, 1);
    gpio_set_level(PIN_EPD_CS1, 1);
    gpio_set_level(PIN_EPD_DC, 0);
    gpio_set_level(PIN_EPD_RST, 1);
    gpio_config_t o = {
        .pin_bit_mask = (1ULL << PIN_EPD_CS) | (1ULL << PIN_EPD_CS1) | (1ULL << PIN_EPD_DC) |
                        (1ULL << PIN_EPD_RST) | (1ULL << PIN_EPD_PWR),
        .mode = GPIO_MODE_OUTPUT,
    };
    gpio_config(&o);
    gpio_config_t i = {
        .pin_bit_mask = 1ULL << PIN_EPD_BUSY,
        .mode = GPIO_MODE_INPUT,
        .pull_up_en = GPIO_PULLUP_ENABLE,
    };
    gpio_config(&i);
    gpio_set_level(PIN_EPD_PWR, 1);
    vTaskDelay(pdMS_TO_TICKS(100));  // stabilisation de l'alimentation du panneau
}

static void pins_off(void)
{
    // Lignes à 0 avant de couper l'alimentation pour ne pas réalimenter le
    // panneau à travers ses diodes de protection, puis maintien pendant le sommeil.
    gpio_set_level(PIN_EPD_CS, 0);
    gpio_set_level(PIN_EPD_CS1, 0);
    gpio_set_level(PIN_EPD_DC, 0);
    gpio_set_level(PIN_EPD_RST, 0);
    vTaskDelay(pdMS_TO_TICKS(100));
    gpio_set_level(PIN_EPD_PWR, 0);
    gpio_hold_en(PIN_EPD_PWR);
    gpio_hold_en(PIN_EPD_CS);
    gpio_hold_en(PIN_EPD_CS1);
    gpio_hold_en(PIN_EPD_DC);
    gpio_hold_en(PIN_EPD_RST);
}

static void init_sequence(void)
{
    gpio_set_level(PIN_EPD_RST, 0);
    vTaskDelay(pdMS_TO_TICKS(20));
    gpio_set_level(PIN_EPD_RST, 1);
    vTaskDelay(pdMS_TO_TICKS(20));
    wait_busy("reset", 5);

    cmd_master(0x74, R74_V, sizeof(R74_V));
    cmd_both(0xF0, RF0_V, sizeof(RF0_V));
    cmd_both(0x00, PSR_V, sizeof(PSR_V));
    cmd_both(0x50, CDI_V, sizeof(CDI_V));
    cmd_both(0x60, R60_V, sizeof(R60_V));
    cmd_both(0x86, R86_V, sizeof(R86_V));
    cmd_both(0xE3, PWS_V, sizeof(PWS_V));
    cmd_both(0x61, TRES_V, sizeof(TRES_V));

    cmd_master(0x01, PWR_V, sizeof(PWR_V));
    vTaskDelay(pdMS_TO_TICKS(10));
    cmd_master(0xB6, RB6_V, sizeof(RB6_V));
    vTaskDelay(pdMS_TO_TICKS(10));
    cmd_master(0x06, BTST_P_V, sizeof(BTST_P_V));
    vTaskDelay(pdMS_TO_TICKS(10));
    cmd_master(0xB7, RB7_V, sizeof(RB7_V));
    vTaskDelay(pdMS_TO_TICKS(10));
    cmd_master(0x05, BTST_N_V, sizeof(BTST_N_V));
    vTaskDelay(pdMS_TO_TICKS(10));
    cmd_master(0xB0, RB0_V, sizeof(RB0_V));
    vTaskDelay(pdMS_TO_TICKS(10));
    cmd_master(0xB1, RB1_V, sizeof(RB1_V));
    vTaskDelay(pdMS_TO_TICKS(10));
}

static void send_half(const uint8_t *fb, gpio_num_t cs, size_t col_offset, uint8_t *line)
{
    const size_t half = EPD_W / 4;    // 300 octets = 600 pixels
    const size_t stride = EPD_W / 2;  // 600 octets par ligne
    gpio_set_level(cs, 0);
    gpio_set_level(PIN_EPD_DC, 0);
    const uint8_t dtm = 0x10;
    tx(&dtm, 1);
    gpio_set_level(PIN_EPD_DC, 1);
    for (int row = 0; row < EPD_H; row++) {
        memcpy(line, fb + (size_t)row * stride + col_offset, half);
        tx(line, half);
    }
    gpio_set_level(cs, 1);
}

esp_err_t epd_show(const uint8_t *fb)
{
    esp_err_t err = bus_init();
    if (err != ESP_OK) {
        ESP_LOGE(TAG, "SPI: %s", esp_err_to_name(err));
        return err;
    }
    uint8_t *line = heap_caps_malloc(EPD_W / 4, MALLOC_CAP_DMA | MALLOC_CAP_INTERNAL);
    if (!line) {
        return ESP_ERR_NO_MEM;
    }
    pins_on();
    init_sequence();

    ESP_LOGI(TAG, "envoi de l'image");
    cmd_both(0xE0, CCSET_V, sizeof(CCSET_V));
    wait_busy("ccset", 5);
    spi_device_acquire_bus(s_spi, portMAX_DELAY);
    send_half(fb, PIN_EPD_CS, 0, line);              // moitié gauche
    send_half(fb, PIN_EPD_CS1, EPD_W / 4, line);     // moitié droite
    spi_device_release_bus(s_spi);
    free(line);

    cmd_both(0x04, NULL, 0);  // mise sous tension
    wait_busy("power on", 10);
    ESP_LOGI(TAG, "rafraîchissement…");
    cmd_both(0x12, DRF_V, sizeof(DRF_V));
    wait_busy("refresh", 60);
    cmd_both(0x02, POF_V, sizeof(POF_V));
    wait_busy("power off", 10);

    // Sommeil profond du contrôleur, puis coupure de son alimentation
    cmd_master(0x07, (const uint8_t[]){0xA5}, 1);
    vTaskDelay(pdMS_TO_TICKS(2));
    pins_off();
    ESP_LOGI(TAG, "affichage terminé");
    return ESP_OK;
}
