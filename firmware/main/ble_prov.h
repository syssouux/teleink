// ble_prov.h — service GATT d'appairage (NimBLE)
//
// Service 7e1e0001-5c1a-4e6b-9f3d-2a7c4b8e9d10
//   ...0002 INFO    (lecture)   {"id","model","fw","w","h","server"}
//   ...0003 WIFI    (lecture)   [{"s":"ssid","r":-50,"a":1}, ...]
//   ...0004 CONFIG  (écriture)  JSON {"ssid","pass","server","name","owner"} en morceaux :
//                               octet 0 = drapeaux (bit0 = premier morceau, bit1 = dernier)
//   ...0005 STATUS  (lecture + notification) {"st":"...","id":"...","msg":"..."}
#pragma once

#include <stdbool.h>
#include <stddef.h>

bool ble_prov_start(const char *device_name, const char *info_json, const char *wifi_json);
void ble_prov_set_status(const char *status_json);
// Attend une configuration complète ; copie le JSON reçu dans out. false si délai dépassé.
bool ble_prov_wait_config(char *out, size_t len, int timeout_ms);
void ble_prov_stop(void);
