// server_url.c — voir server_url.h.
#include "server_url.h"

#include <ctype.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>

bool server_url_upgrade(char *url, size_t n)
{
    const char *host;
    if (strncasecmp(url, "http://", 7) == 0) {
        host = url + 7;
    } else if (strncasecmp(url, "https://", 8) == 0) {
        host = url + 8;
    } else {
        return false;
    }
    size_t hl = strcspn(host, "/?#:");
    if (host[hl] == ':') return false;               // port explicite : pas une page perso
    static const char suffix[] = ".free.fr";
    const size_t sl = sizeof(suffix) - 1;
    if (hl <= sl || strncasecmp(host + hl - sl, suffix, sl) != 0) return false;
    size_t ll = hl - sl;                             // <login>
    if (ll > 63) return false;
    for (size_t i = 0; i < ll; i++) {
        // un point : déjà <login>.pages-perso.free.fr, ou autre sous-domaine
        if (!isalnum((unsigned char)host[i]) && host[i] != '-') return false;
    }
    static const char *const not_pages[] = {"www", "ftpperso", "assistance", "portail", "subscribe",
                                            "adsl", "mail", "imp", "pages-perso"};
    for (size_t i = 0; i < sizeof(not_pages) / sizeof(not_pages[0]); i++) {
        if (strlen(not_pages[i]) == ll && strncasecmp(host, not_pages[i], ll) == 0) return false;
    }
    char out[192];
    int w = snprintf(out, sizeof(out), "https://%.*s.pages-perso.free.fr%s", (int)ll, host, host + hl);
    if (w < 0 || (size_t)w >= sizeof(out) || (size_t)w >= n) return false;
    for (size_t i = 8; i < 8 + ll; i++) out[i] = (char)tolower((unsigned char)out[i]);
    memcpy(url, out, (size_t)w + 1);
    return true;
}
