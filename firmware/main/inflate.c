// inflate.c — CRC-32 et décompression deflate brute (photos, illustration des écrans).
// Sur le cadre : décompresseur de la ROM de l'ESP32-S3 ; sur PC (tests) : zlib.

#include <stdlib.h>
#include <string.h>

#include "photos.h"

uint32_t tk_crc32(const uint8_t *data, size_t len)
{
    // CRC-32 IEEE standard (identique à crc32() de PHP et de zlib)
    static uint32_t table[256];
    static bool ready;
    if (!ready) {
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t c = i;
            for (int k = 0; k < 8; k++) {
                c = (c & 1) ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            }
            table[i] = c;
        }
        ready = true;
    }
    uint32_t crc = 0xFFFFFFFFu;
    for (size_t i = 0; i < len; i++) {
        crc = table[(crc ^ data[i]) & 0xFF] ^ (crc >> 8);
    }
    return crc ^ 0xFFFFFFFFu;
}

#ifdef TK_HOST
#include <zlib.h>

bool tk_inflate(const uint8_t *src, size_t n, uint8_t *dst, size_t cap)
{
    z_stream z;
    memset(&z, 0, sizeof(z));
    if (inflateInit2(&z, -15) != Z_OK) return false;
    z.next_in = (Bytef *)src;
    z.avail_in = (uInt)n;
    z.next_out = dst;
    z.avail_out = (uInt)cap;
    int r = inflate(&z, Z_FINISH);
    bool ok = r == Z_STREAM_END && z.total_out == cap;
    inflateEnd(&z);
    return ok;
}

#else
#include "esp_heap_caps.h"
#include "miniz.h"

bool tk_inflate(const uint8_t *src, size_t n, uint8_t *dst, size_t cap)
{
    // ~11 Ko : sur le tas plutôt que sur la pile de la tâche principale
    tinfl_decompressor *d = heap_caps_malloc(sizeof(tinfl_decompressor), MALLOC_CAP_8BIT);
    if (!d) return false;
    tinfl_init(d);
    size_t in = n, out = cap;
    tinfl_status st = tinfl_decompress(d, src, &in, dst, dst, &out, TINFL_FLAG_USING_NON_WRAPPING_OUTPUT_BUF);
    free(d);
    return st == TINFL_STATUS_DONE && out == cap;
}
#endif
