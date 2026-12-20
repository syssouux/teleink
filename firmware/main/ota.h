#pragma once
#include "esp_err.h"

// Télécharge et installe un firmware (HTTP ou HTTPS). Redémarre en cas de succès.
esp_err_t ota_update(const char *url);
// À appeler après une synchronisation réussie : valide la nouvelle version
// (sinon le chargeur d'amorçage revient à l'ancienne au prochain démarrage).
void ota_mark_valid(void);
