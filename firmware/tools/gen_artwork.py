#!/usr/bin/env python3
"""Génère l'illustration des écrans d'accueil et de configuration du cadre.

Paysage « heure dorée » dessiné directement avec les 6 encres du Spectra 6 :
aplats francs (le rendu le plus éclatant possible sur ce panneau) et dégradés
en tramage ordonné (Bayer 8x8), régulier et calme sur l'encre électronique.

Produit, dans firmware/main/ :
  art_portrait.bin.z   1200 x 1600, 4 bits/pixel (pixel de gauche dans le quartet haut)
  art_landscape.bin.z  1600 x 1200
compressés en deflate brut (décompressés par la ROM de l'ESP32-S3), ainsi que
des aperçus PNG dans tools/preview/.

    python3 tools/gen_artwork.py
"""
import math
import os
import random
import zlib

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
MAIN = os.path.join(HERE, "..", "main")
PREVIEW = os.path.join(HERE, "preview")

# Indices des encres -> codes du panneau
K, W, Y, R, B, G = 0, 1, 2, 3, 4, 5
CODES = np.array([0x0, 0x1, 0x2, 0x3, 0x5, 0x6], np.uint8)
# Couleurs perçues (pour l'aperçu)
PERCEIVED = np.array([[2, 2, 2], [190, 200, 200], [205, 202, 0], [135, 19, 0], [5, 64, 158], [39, 102, 60]], np.uint8)

BAYER8 = np.array([
    [0, 32, 8, 40, 2, 34, 10, 42],
    [48, 16, 56, 24, 50, 18, 58, 26],
    [12, 44, 4, 36, 14, 46, 6, 38],
    [60, 28, 52, 20, 62, 30, 54, 22],
    [3, 35, 11, 43, 1, 33, 9, 41],
    [51, 19, 59, 27, 49, 17, 57, 25],
    [15, 47, 7, 39, 13, 45, 5, 37],
    [63, 31, 55, 23, 61, 29, 53, 21],
], np.float32) / 64.0 + 1 / 128.0


class Canvas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.img = np.full((h, w), W, np.uint8)
        yy, xx = np.mgrid[0:h, 0:w]
        self.x = xx.astype(np.float32)
        self.y = yy.astype(np.float32)
        self.thr = BAYER8[yy % 8, xx % 8]

    def mix(self, mask, c1, c2, t):
        """Mélange tramé : proportion t (scalaire ou tableau) de c2 dans c1."""
        t = np.broadcast_to(np.asarray(t, np.float32), mask.shape)
        pick = np.where(self.thr < t, c2, c1).astype(np.uint8)
        self.img[mask] = pick[mask]

    def fill(self, mask, c):
        self.img[mask] = c


def ridge(xs, pts):
    """Ligne de crête linéaire par morceaux : pts = [(x, y), ...] triés."""
    px = np.array([p[0] for p in pts], np.float32)
    py = np.array([p[1] for p in pts], np.float32)
    return np.interp(xs, px, py)


def render(w, h, seed=7):
    rnd = random.Random(seed)
    c = Canvas(w, h)
    x, y = c.x, c.y
    land = w > h
    hz = h * (0.50 if not land else 0.52)  # ligne d'horizon (pied des montagnes)

    # --- Ciel : bleu en haut -> bleu clair -> blanc -> jaune près de l'horizon
    sky = y < hz
    v = y / hz
    c.mix(sky & (v < 0.42), B, W, np.clip(v / 0.42, 0, 1) * 0.55)
    band = sky & (v >= 0.42) & (v < 0.72)
    c.mix(band, B, W, 0.55 + (v - 0.42) / 0.30 * 0.45)
    low = sky & (v >= 0.72)
    c.mix(low, W, Y, np.clip((v - 0.72) / 0.28, 0, 1) * 0.85)

    # --- Soleil couchant : disque jaune, halo tramé, lueur orangée sur l'horizon
    sx, sy = (w * 0.66, hz * 0.80) if not land else (w * 0.68, hz * 0.80)
    sr = min(w, h) * 0.10
    d = np.hypot(x - sx, y - sy)
    glow = sky & (v > 0.86)
    c.mix(glow, Y, R, np.clip((v - 0.86) / 0.14, 0, 1) * 0.22)
    halo = sky & (d < sr * 2.0) & (d >= sr)
    c.mix(halo, W, Y, np.clip(1 - (d - sr) / sr, 0, 1) * 0.95)
    c.fill(sky & (d < sr), Y)

    # --- Nuages : bandes blanches allongées
    for (cx, cy, cw, ch) in ([(0.18, 0.22, 0.30, 0.035), (0.42, 0.13, 0.22, 0.025), (0.86, 0.30, 0.26, 0.03)]
                             if not land else
                             [(0.12, 0.25, 0.20, 0.035), (0.36, 0.14, 0.16, 0.028), (0.92, 0.36, 0.18, 0.03)]):
        e = ((x - cx * w) / (cw * w)) ** 2 + ((y - cy * hz) / (ch * h)) ** 2
        c.fill(sky & (e < 1), W)
        e2 = ((x - (cx + cw * 0.25) * w) / (cw * 0.55 * w)) ** 2 + ((y - (cy - 0.02) * hz) / (ch * 0.9 * h)) ** 2
        c.fill(sky & (e2 < 1), W)

    # --- Montagnes : triangles dessinés du fond vers l'avant.
    # (x du sommet, hauteur relative, demi-largeur, plan) ; plan 0 = lointain
    if not land:
        peaks = [(0.05, 0.13, 0.16, 0), (0.30, 0.16, 0.18, 0), (0.55, 0.12, 0.15, 0), (0.80, 0.17, 0.20, 0),
                 (0.98, 0.12, 0.14, 0),
                 (0.14, 0.11, 0.22, 1), (0.40, 0.25, 0.26, 1), (0.66, 0.15, 0.20, 1), (0.92, 0.13, 0.22, 1)]
    else:
        peaks = [(0.04, 0.12, 0.12, 0), (0.22, 0.17, 0.14, 0), (0.45, 0.13, 0.12, 0), (0.62, 0.18, 0.15, 0),
                 (0.85, 0.14, 0.13, 0), (1.00, 0.16, 0.10, 0),
                 (0.10, 0.10, 0.16, 1), (0.34, 0.26, 0.19, 1), (0.55, 0.16, 0.15, 1), (0.80, 0.12, 0.17, 1),
                 (0.97, 0.15, 0.12, 1)]
    for plane in (0, 1):
        for (pxr, ph, hw, pl) in peaks:
            if pl != plane:
                continue
            px_, py_ = pxr * w, hz - ph * h
            half = hw * w
            top = py_ + np.abs(x - px_) * (hz - py_) / half  # flancs du triangle
            m = (y >= top) & (y < hz + 2)
            lit = x < px_ + (y - py_) * 0.18  # arête légèrement inclinée
            if plane == 0:
                c.mix(m & lit, B, W, 0.45)
                c.mix(m & ~lit, B, W, 0.25)
            else:
                c.fill(m & lit, B)
                c.mix(m & ~lit, B, K, 0.30)
                if ph > 0.14:  # neige sur les grands sommets
                    snow_line = py_ + (hz - py_) * 0.22 + h * 0.008 * np.sin(x / (w * 0.006))
                    sm = m & (y < snow_line)
                    c.fill(sm & lit, W)
                    c.mix(sm & ~lit, W, B, 0.30)

    # --- Lac : reflets (bandes horizontales bleu/blanc), rives vertes
    lake_bot = hz + h * (0.09 if not land else 0.11)
    lake = (y >= hz) & (y < lake_bot)
    t = (y - hz) / (lake_bot - hz)
    c.mix(lake, W, B, 0.35 + 0.45 * t)
    ripple = lake & ((np.floor((y - hz) / 9) % 3) == 0) & (np.sin(x / 37.0 + y / 11.0) > 0.55)
    c.fill(ripple, W)
    # reflet du soleil
    refl = lake & (np.abs(x - sx) < sr * (0.9 - 0.6 * t)) & ((np.floor((y - hz) / 7) % 2) == 0)
    c.fill(refl, Y)

    # --- Collines (vert), deux plans
    hill1 = lake_bot - h * 0.025 + h * 0.03 * np.sin(x / w * math.pi * 2.2 + 0.6)
    m_h1 = y >= hill1
    c.mix(m_h1, G, Y, 0.22)
    hill2 = lake_bot + h * 0.055 + h * 0.035 * np.sin(x / w * math.pi * 1.6 + 2.3)
    m_h2 = y >= hill2
    c.fill(m_h2, G)
    hill3 = lake_bot + h * 0.16 + h * 0.03 * np.sin(x / w * math.pi * 1.2 + 4.0)
    m_h3 = y >= hill3
    c.mix(m_h3, G, K, 0.30)

    # --- Sapins sur la deuxième colline
    tx = 0.06
    rnd2 = random.Random(seed + 1)
    trees = []
    while tx < 0.98:
        trees.append(tx)
        tx += rnd2.uniform(0.035, 0.08) * (0.75 if land else 1.0)
    for tx in trees:
        if (0.30 < tx < 0.52) and rnd2.random() < 0.6:
            continue  # clairière
        bx = tx * w
        base = lake_bot + h * 0.055 + h * 0.035 * math.sin(tx * math.pi * 1.6 + 2.3) + h * 0.03
        th = h * rnd2.uniform(0.075, 0.11)
        tw = th * 0.42
        inside = (y <= base) & (y >= base - th) & (np.abs(x - bx) <= (y - (base - th)) / th * tw / 2)
        # étages du sapin
        tiers = ((y - (base - th)) / th * 3) % 1 > 0.18
        c.fill(inside & tiers, K)
        c.mix(inside & ~tiers, K, G, 0.5)
        trunk = (y > base) & (y < base + th * 0.10) & (np.abs(x - bx) < tw * 0.07)
        c.fill(trunk, K)

    # --- Fleurs dans la prairie (petits points rouges et jaunes)
    rnd3 = np.random.default_rng(seed)
    meadow_top = int(lake_bot + h * 0.12)
    for _ in range(int(w * h / 9000)):
        fx = int(rnd3.uniform(0, w))
        fy = int(rnd3.uniform(meadow_top, h))
        if fy >= h or fy < hill2[fy, fx] + 6:
            continue
        r_ = 3 + int((fy - meadow_top) / (h - meadow_top + 1) * 5)
        col = R if rnd3.random() < 0.6 else Y
        dd = (x[max(0, fy - r_):fy + r_ + 1, max(0, fx - r_):fx + r_ + 1] - fx) ** 2 + \
             (y[max(0, fy - r_):fy + r_ + 1, max(0, fx - r_):fx + r_ + 1] - fy) ** 2
        sub = c.img[max(0, fy - r_):fy + r_ + 1, max(0, fx - r_):fx + r_ + 1]
        sub[dd <= r_ * r_] = col

    # --- Oiseaux
    for (bxr, byr, s) in [(0.22, 0.36, 1.0), (0.28, 0.33, 0.8), (0.33, 0.38, 0.7)]:
        bx_, by_ = bxr * w, byr * hz
        L = min(w, h) * 0.03 * s
        for side in (-1, 1):
            xx0 = bx_ + side * L
            seg = (np.abs(x - (bx_ + xx0) / 2) <= L / 2) & sky
            yl = by_ - (np.abs(x - bx_) / L) * L * 0.35
            c.fill(seg & (np.abs(y - yl) < 3.2 * s + 1), K)
    return c.img


def pack(idx):
    codes = CODES[idx]
    return ((codes[:, 0::2] << 4) | codes[:, 1::2]).astype(np.uint8).tobytes()


def main():
    os.makedirs(PREVIEW, exist_ok=True)
    for name, (w, h) in [("portrait", (1200, 1600)), ("landscape", (1600, 1200))]:
        idx = render(w, h)
        raw = pack(idx)
        comp = zlib.compressobj(9, zlib.DEFLATED, -15, 9)
        z = comp.compress(raw) + comp.flush()
        with open(os.path.join(MAIN, f"art_{name}.bin.z"), "wb") as f:
            f.write(z)
        Image.fromarray(PERCEIVED[idx]).save(os.path.join(PREVIEW, f"art_{name}.png"))
        print(f"{name}: {w}x{h}, {len(raw)} -> {len(z)} octets")


if __name__ == "__main__":
    main()
