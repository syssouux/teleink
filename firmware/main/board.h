// board.h — Seeed reTerminal E1004 (ESP32-S3, 13,3" E Ink Spectra 6, 1200x1600)
//
// Brochage repris des sources open source qui pilotent déjà ce matériel :
//   - Seeed-Projects/OSHW-reTerminal-Series-E-D (MIT), boards/reterminal_e1004/config.h
//   - aitjcize/esp32-photoframe (MIT), board_seeedstudio_reterminal_e1004.h
#pragma once

#include <stdbool.h>
#include <stdint.h>
#include "driver/gpio.h"
#include "esp_err.h"

// ---- Panneau e-paper (contrôleur double puce : moitié gauche CS, moitié droite CS1)
#define PIN_EPD_SCK     GPIO_NUM_7
#define PIN_EPD_MOSI    GPIO_NUM_9
#define PIN_SPI_MISO    GPIO_NUM_8   // lecture de la microSD (le panneau n'en a pas besoin)
#define PIN_EPD_CS      GPIO_NUM_10  // maître (moitié gauche)
#define PIN_EPD_CS1     GPIO_NUM_2   // esclave (moitié droite)
#define PIN_EPD_DC      GPIO_NUM_11
#define PIN_EPD_RST     GPIO_NUM_38
#define PIN_EPD_BUSY    GPIO_NUM_13
#define PIN_EPD_PWR     GPIO_NUM_12  // interrupteur d'alimentation du panneau (actif haut)

// ---- microSD (même bus SPI que le panneau) : hors tension sauf pendant les accès
#define PIN_SD_PWR      GPIO_NUM_16  // actif haut
#define PIN_SD_CS       GPIO_NUM_14
#define BOARD_SPI_HOST  SPI2_HOST

// ---- Boutons en façade (actifs bas). Tous réveillent l'écran.
#define PIN_KEY_REFRESH GPIO_NUM_5
#define PIN_KEY_RIGHT   GPIO_NUM_3
#define PIN_KEY_LEFT    GPIO_NUM_4
#define KEYS_MASK ((1ULL << PIN_KEY_REFRESH) | (1ULL << PIN_KEY_RIGHT) | (1ULL << PIN_KEY_LEFT))

// ---- Divers
#define PIN_LED         GPIO_NUM_48  // LED verte, active haut
#define PIN_BUZZER      GPIO_NUM_45
#define PIN_POWER_EN    GPIO_NUM_46  // mis à 1 au démarrage comme le firmware Seeed
#define PIN_BAT_EN      GPIO_NUM_21  // active le pont diviseur de mesure batterie
#define BAT_ADC_GPIO    1            // GPIO1 = ADC1 canal 0, pont 1/2

// ---- Bus I2C interne : RTC PCF8563 (0x51), chargeur SY6974B (0x6B), SHT40 (0x44)
#define PIN_I2C_SDA     GPIO_NUM_19
#define PIN_I2C_SCL     GPIO_NUM_20
#define I2C_ADDR_RTC    0x51
#define I2C_ADDR_CHG    0x6B

// ---- Géométrie native du panneau (portrait)
#define EPD_W           1200
#define EPD_H           1600
#define EPD_BUF_SIZE    (EPD_W / 2 * EPD_H)   // 4 bits/pixel = 960 000 octets

// ---- Identité matérielle annoncée au serveur
#define BOARD_MODEL     "e1004"

typedef struct {
    int mv;          // tension batterie (mV), -1 si inconnue
    int pct;         // 0..100, -1 si inconnu
    bool plugged;    // alimentation USB présente
    bool charging;   // charge en cours
    bool charge_done;
} power_status_t;

void board_init_early(void);
// Bus SPI partagé panneau + microSD (initialisé une seule fois).
esp_err_t board_spi_bus(void);
// Alimentation de la microSD (CS ramené à 0 quand elle est coupée).
void board_sd_power(bool on);
void board_led(bool on);
void board_beep(int freq_hz, int ms);
bool board_any_key_down(void);
uint64_t board_keys_down_mask(void);

esp_err_t board_i2c_init(void);
void board_read_power(power_status_t *out);

// Horloge temps réel PCF8563 (UTC). Retourne false si l'heure n'est pas fiable.
bool board_rtc_get(int64_t *epoch);
bool board_rtc_set(int64_t epoch);

// Prépare les broches et le chargeur pour le sommeil profond puis dort.
// seconds <= 0 : pas de réveil par minuterie (uniquement les boutons).
void board_deep_sleep(int64_t seconds) __attribute__((noreturn));
