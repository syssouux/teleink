// net.h — WiFi station : connexion rapide, scan pour l'appairage.
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include "esp_err.h"

typedef enum {
    NET_OK = 0,
    NET_ERR_NOT_FOUND,   // réseau introuvable
    NET_ERR_AUTH,        // mot de passe refusé
    NET_ERR_TIMEOUT,     // pas d'adresse IP à temps
} net_result_t;

esp_err_t net_init(void);                      // pile réseau + pilote WiFi (une seule fois)
net_result_t net_connect(const char *ssid, const char *pass, int timeout_ms);
int net_rssi(void);
// Liste JSON compacte des réseaux visibles : [{"s":"Box","r":-52,"a":1},...] (max len octets)
void net_scan_json(char *out, size_t len);
void net_stop(void);
