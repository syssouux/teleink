#!/usr/bin/env python3
"""Génère main/emoji.bin : les émojis Twemoji convertis pour les 6 encres du panneau.

Le fichier généré est déjà livré ; ce script ne sert que pour changer de taille
ou de jeu d'émojis.

    git clone --depth 1 --filter=blob:none --sparse https://github.com/jdecked/twemoji
    (cd twemoji && git sparse-checkout set assets/72x72)
    python3 tools/gen_emoji.py --twemoji twemoji/assets/72x72

Graphismes : Twemoji (https://github.com/jdecked/twemoji), licence CC BY 4.0.

Conversion « à plat » plutôt que tramée : chaque couleur des dessins Twemoji
(aplats) est rangée par teinte vers l'encre la plus proche (le orange des
contours devient rouge, le brun des visages noir…) ; seules les teintes claires
(rose, bleu ciel) et les gris sont rendus par une trame régulière avec du blanc.

Format (petit-boutiste) :
    en-tête   "TKE1", u16 taille (px), u16 nombre, u32 nombre de points de code
    fiches    u32 position dans la table des points de code, u8 longueur,
              u8 0, u16 taille compressée, u32 position des données
    points    u32 … (séquences sans U+FE0F), fiches triées par séquence
    données   image taille x taille, 4 bits/pixel (codes du panneau, 0xF =
              transparent), deflate brut
"""
import argparse
import math
import os
import struct
import zlib

import numpy as np
from PIL import Image

K, W, Y, R, B, G, T = 0, 1, 2, 3, 5, 6, 15
BAYER = (np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]) + 0.5) / 16
INK_L = {R: 0.55, B: 0.50, G: 0.58}   # clarté Oklab « typique » des encres colorées
SKIN = {0x1F3FB, 0x1F3FC, 0x1F3FD, 0x1F3FE, 0x1F3FF}


def s2l(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def to_oklab(rgb):
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    l = np.cbrt(np.maximum(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b, 0))
    m = np.cbrt(np.maximum(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b, 0))
    s = np.cbrt(np.maximum(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b, 0))
    return np.stack([0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                     1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                     0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s], -1)


def ink_map(lab):
    """Encre par pixel (-1 = gris neutre) selon teinte et clarté."""
    L, a, b = lab[..., 0], lab[..., 1], lab[..., 2]
    C = np.hypot(a, b)
    h = np.degrees(np.arctan2(b, a)) % 360
    ink = np.full(L.shape, -1, int)
    chroma = ~((C < 0.045) | ((C < 0.07) & (L > 0.6)) | ((C < 0.09) & (L > 0.6) & (h >= 30) & (h < 110)))
    dark = chroma & (L < 0.36) & (C < 0.12)
    ink[dark] = K
    c = chroma & ~dark
    red = c & ((h >= 315) | (h < 45))
    orange = c & (h >= 45) & (h < 75)
    yellow = c & (h >= 75) & (h < 118)
    green = c & (h >= 118) & (h < 185)
    blue = c & (h >= 185) & (h < 315)
    ink[red] = R
    ink[orange] = np.where(L[orange] > 0.80, Y, R)   # contours orangés -> rouge
    ink[yellow] = np.where(L[yellow] > 0.52, Y, K)    # jaune sombre (brun) -> noir
    ink[green] = G
    ink[blue] = B
    return ink


def quantize(img, size):
    im = img.convert("RGBA").resize((size, size), Image.LANCZOS)
    a = np.asarray(im, float) / 255
    alpha = a[..., 3]
    rgb = a[..., :3] * alpha[..., None] + (1 - alpha[..., None])
    lab = to_oklab(s2l(rgb))
    L = lab[..., 0]
    ink = ink_map(lab)
    yy, xx = np.mgrid[0:size, 0:size]
    t = BAYER[yy % 4, xx % 4]
    out = np.full((size, size), T, np.uint8)
    # gris : noir / blanc en trame
    gray = ink == -1
    f = np.clip((L - 0.35) / (0.92 - 0.35), 0, 1)
    out[gray] = np.where(f[gray] > t[gray], W, K)
    # encres pleines
    for k in (K, Y):
        m = ink == k
        out[m] = k
    # rouge / bleu / vert : teintes claires mêlées de blanc
    for k, il in INK_L.items():
        m = ink == k
        light = m & (L > il + 0.08)
        out[m & ~light] = k
        fl = (L - il) / (0.97 - il)
        out[light] = np.where(fl[light] > t[light], W, k)
    out[alpha < 0.5] = T
    return out


def pack(codes):
    flat = codes.ravel()
    if len(flat) % 2:
        flat = np.append(flat, T)
    return bytes(((flat[0::2] << 4) | flat[1::2]).astype(np.uint8))


def deflate(raw):
    c = zlib.compressobj(9, zlib.DEFLATED, -15)
    return c.compress(raw) + c.flush()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--twemoji", required=True, help="dossier assets/72x72 de Twemoji")
    ap.add_argument("--size", type=int, default=48)
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "main", "emoji.bin"))
    ap.add_argument("--with-skin-tones", action="store_true", help="inclure les variantes de couleur de peau")
    args = ap.parse_args()

    seen = {}
    for name in sorted(os.listdir(args.twemoji)):
        if not name.endswith(".png"):
            continue
        cps = [int(p, 16) for p in name[:-4].split("-")]
        key = tuple(c for c in cps if c != 0xFE0F)
        if not key or (not args.with_skin_tones and any(c in SKIN for c in key)):
            continue  # teintes de peau : rendues avec l'émoji de base (jaune)
        if key in seen:
            continue
        seen[key] = os.path.join(args.twemoji, name)

    keys = sorted(seen)
    pool, entries, data = [], [], bytearray()
    for key in keys:
        z = deflate(pack(quantize(Image.open(seen[key]), args.size)))
        entries.append((len(pool), len(key), len(z), len(data)))
        pool.extend(key)
        data += z

    out = bytearray(b"TKE1")
    out += struct.pack("<HHI", args.size, len(keys), len(pool))
    for off, ln, zl, do in entries:
        out += struct.pack("<IBBHI", off, ln, 0, zl, do)
    out += struct.pack("<%dI" % len(pool), *pool)
    out += data
    with open(args.out, "wb") as f:
        f.write(out)
    print("écrit %s : %d émojis, %d Ko" % (os.path.abspath(args.out), len(keys), len(out) // 1024))


if __name__ == "__main__":
    main()
