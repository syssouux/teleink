// server_url.h — adresse du serveur : passage automatique en HTTPS chez Free.
#pragma once

#include <stdbool.h>
#include <stddef.h>

// Pages perso Free : l'ancienne adresse http://<login>.free.fr/… n'existe qu'en
// clair ; la même page est servie en HTTPS sur https://<login>.pages-perso.free.fr/….
// Réécrit url sur place (si le résultat tient dans n octets) ; true si changée.
bool server_url_upgrade(char *url, size_t n);
