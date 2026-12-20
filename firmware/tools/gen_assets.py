#!/usr/bin/env python3
"""Génère main/assets_gen.h : polices bitmap 1 bit + icônes couleur pour l'écran.

Le fichier généré est déjà livré dans le dépôt : ce script ne sert que si vous
voulez changer de police, de taille ou ajouter des caractères.

    python3 tools/gen_assets.py

Polices (tools/fonts/, SIL Open Font License 1.1, intégrables dans un firmware) :
  - Nunito (https://github.com/googlefonts/nunito) : textes, date, météo ;
  - Lora Italique (https://github.com/cyrealtype/Lora-Cyrillic) : messages des photos.
Ce sont des polices variables : la graisse se choisit dans FONTS ci-dessous.
Pour changer de police, déposez le .ttf dans tools/fonts/ et modifiez FONTS.
"""
import argparse
import os
from PIL import Image, ImageDraw, ImageFont

# Jeu de caractères : ASCII, Latin-1 et Latin étendu A (toutes les langues
# d'Europe de l'Ouest et centrale : les messages des photos sont libres) +
# typographie utile. Trié par point de code : le firmware cherche par dichotomie.
CHARSET = sorted(
    set([chr(c) for c in range(0x20, 0x7F)]
        + [chr(c) for c in range(0xA0, 0x180)]
        + list("’‘‚“”„…•–—€→\u2009\u202f")),
    key=ord,
)

FONTS = [
    # nom C,       fichier,           taille px, graisse
    ("font_h1", "Nunito.ttf", 60, 800),          # titres des écrans
    ("font_body", "Nunito.ttf", 40, 600),        # paragraphes
    ("font_small", "Nunito.ttf", 30, 700),       # petites lignes (prénom, date sous un message)
    ("font_band", "Nunito.ttf", 46, 800),        # bandeau : date, températures
    ("font_note", "Lora-Italic.ttf", 52, 600),   # bandeau : message de la photo
    ("font_note_s", "Lora-Italic.ttf", 42, 600), # message long (2 lignes)
]


def load_font(path, size, weight):
    font = ImageFont.truetype(path, size)
    if weight is not None:
        try:
            axes = font.get_variation_axes()
        except OSError:
            axes = []
        if axes:
            vals = []
            for a in axes:
                name = a.get("name", b"")
                name = name.decode() if isinstance(name, bytes) else str(name)
                vals.append(weight if name.lower().startswith("weight") else a.get("default", 0))
            font.set_variation_by_axes(vals)
    return font

# Codes couleur Spectra 6 (identiques au firmware et à l'appli)
C_BLACK, C_WHITE, C_YELLOW, C_RED, C_BLUE, C_GREEN, C_TRANSPARENT = 0, 1, 2, 3, 5, 6, 0xF
PALETTE_RGB = {
    (0, 0, 0): C_BLACK,
    (255, 255, 255): C_WHITE,
    (255, 255, 0): C_YELLOW,
    (255, 0, 0): C_RED,
    (0, 0, 255): C_BLUE,
    (0, 160, 0): C_GREEN,
}


def render_font(name, path, size, weight, out):
    font = load_font(path, size, weight)
    ascent, descent = font.getmetrics()
    glyphs = []
    bits = bytearray()
    for ch in CHARSET:
        cp = ord(ch)
        adv = int(round(font.getlength(ch)))
        bbox = font.getbbox(ch, anchor="ls")
        x0, y0, x1, y1 = bbox
        w, h = max(0, x1 - x0), max(0, y1 - y0)
        offset = len(bits)
        if w > 0 and h > 0:
            # rendu suréchantillonné puis seuillage : bords plus propres en 1 bit
            ss = 4
            big = load_font(path, size * ss, weight)
            img = Image.new("L", (w * ss + 8 * ss, h * ss + 8 * ss), 0)
            d = ImageDraw.Draw(img)
            d.text((-x0 * ss + 4 * ss, -y0 * ss + 4 * ss), ch, font=big, fill=255, anchor="ls")
            img = img.resize((w + 8, h + 8), Image.LANCZOS).crop((4, 4, 4 + w, 4 + h))
            stride = (w + 7) // 8
            px = img.load()
            for yy in range(h):
                row = bytearray(stride)
                for xx in range(w):
                    if px[xx, yy] >= 110:
                        row[xx // 8] |= 0x80 >> (xx % 8)
                bits += row
        glyphs.append((cp, w, h, x0, y0, adv, offset))

    out.append(f"static const uint8_t {name}_bits[] = {{")
    for i in range(0, len(bits), 24):
        out.append("    " + ",".join(f"0x{b:02x}" for b in bits[i:i + 24]) + ",")
    out.append("};")
    out.append(f"static const tk_glyph_t {name}_glyphs[] = {{")
    for g in glyphs:
        out.append("    {%d,%d,%d,%d,%d,%d,%d}," % g)
    out.append("};")
    out.append(
        f"static const tk_font_t {name} = {{ {ascent + descent}, {ascent}, "
        f"{len(glyphs)}, {name}_glyphs, {name}_bits }};"
    )
    out.append("")


def to_codes(img):
    """Image RGBA -> tableau de codes 4 bits (0xF = transparent)."""
    w, h = img.size
    px = img.load()
    codes = []
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a < 128:
                codes.append(C_TRANSPARENT)
                continue
            best, bd = C_BLACK, 1e9
            for rgb, code in PALETTE_RGB.items():
                d = (r - rgb[0]) ** 2 + (g - rgb[1]) ** 2 + (b - rgb[2]) ** 2
                if d < bd:
                    best, bd = code, d
            codes.append(best)
    return codes


def emit_icon(name, img, out, codes=None):
    w, h = img.size
    codes = codes if codes is not None else to_codes(img)
    packed = bytearray()
    for i in range(0, len(codes), 2):
        hi = codes[i]
        lo = codes[i + 1] if i + 1 < len(codes) else C_TRANSPARENT
        packed.append((hi << 4) | lo)
    out.append(f"static const uint8_t {name}_px[] = {{")
    for i in range(0, len(packed), 24):
        out.append("    " + ",".join(f"0x{b:02x}" for b in packed[i:i + 24]) + ",")
    out.append("};")
    out.append(f"static const tk_icon_t {name} = {{ {w}, {h}, {name}_px }};")
    out.append("")


def draw_bolt(size):
    ss = 4
    W, H = size[0] * ss, size[1] * ss
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    pts = [(0.62, 0.0), (0.12, 0.56), (0.45, 0.56), (0.34, 1.0), (0.88, 0.40), (0.55, 0.40), (0.70, 0.0)]
    poly = [(x * W, y * H) for x, y in pts]
    d.polygon(poly, fill=(255, 255, 0, 255), outline=(0, 0, 0, 255), width=3 * ss)
    return img.resize(size, Image.NEAREST)


def draw_wifi_off(size):
    ss = 4
    W, H = size[0] * ss, size[1] * ss
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx, cy = W / 2, H * 0.86
    lw = int(W * 0.09)
    for r in (0.80, 0.55, 0.30):
        rr = W * r * 0.62
        d.arc((cx - rr, cy - rr, cx + rr, cy + rr), 225, 315, fill=(0, 0, 0, 255), width=lw)
    d.ellipse((cx - lw, cy - lw, cx + lw, cy + lw), fill=(0, 0, 0, 255))
    d.line((W * 0.12, H * 0.08, W * 0.88, H * 0.92), fill=(255, 0, 0, 255), width=int(lw * 1.1))
    return img.resize(size, Image.NEAREST)


def draw_heart(size):
    ss = 4
    W, H = size[0] * ss, size[1] * ss
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    r = W * 0.27
    d.ellipse((W * 0.5 - 2 * r, H * 0.08, W * 0.5, H * 0.08 + 2 * r), fill=(255, 0, 0, 255))
    d.ellipse((W * 0.5, H * 0.08, W * 0.5 + 2 * r, H * 0.08 + 2 * r), fill=(255, 0, 0, 255))
    d.polygon([(W * 0.5 - 2 * r + W * 0.02, H * 0.08 + r * 1.35), (W * 0.5 + 2 * r - W * 0.02, H * 0.08 + r * 1.35),
               (W * 0.5, H * 0.95)], fill=(255, 0, 0, 255))
    return img.resize(size, Image.NEAREST)


# --- Météo : 8 pictogrammes 112 x 104 (codes WMO regroupés, voir weather.c)
# Nuages gris (trame noir / blanc) cernés de noir, soleil jaune cerclé de rouge,
# gouttes et flocons bleus. Dessinés 4 fois plus grands puis réduits.
WX_W, WX_H = 112, 104
SS = 4
YEL, RED, BLU, BLK, WHT = (255, 230, 0, 255), (220, 30, 30, 255), (30, 80, 210, 255), (0, 0, 0, 255), (255, 255, 255, 255)
GRAY_L, GRAY_D = (200, 200, 200, 255), (120, 120, 120, 255)   # rendus en trame noir / blanc
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def _sun(d, cx, cy, r, rays=True):
    import math
    s = SS
    if rays:
        lw = r * 0.30
        for k in range(8):
            a = k * math.pi / 4
            x0, y0 = cx + math.cos(a) * r * 1.42, cy + math.sin(a) * r * 1.42
            x1, y1 = cx + math.cos(a) * r * 1.80, cy + math.sin(a) * r * 1.80
            for color, g in ((RED, 2.6 * s), (YEL, 0)):
                ww = lw + 2 * g
                d.line((x0, y0, x1, y1), fill=color, width=int(ww))
                for px, py in ((x0, y0), (x1, y1)):
                    d.ellipse((px - ww / 2, py - ww / 2, px + ww / 2, py + ww / 2), fill=color)
    d.ellipse((cx - r - 3 * s, cy - r - 3 * s, cx + r + 3 * s, cy + r + 3 * s), fill=RED)
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=YEL)


def _cloud(d, x, y, w, h, fill=GRAY_L):
    """Nuage : grosse bosse au centre, petites bosses, bas plat arrondi, contour noir."""
    lw = 5 * SS
    parts = [
        ("e", x + w * 0.04, y + h * 0.42, x + w * 0.40, y + h * 0.98),
        ("e", x + w * 0.24, y + h * 0.00, x + w * 0.74, y + h * 0.78),
        ("e", x + w * 0.56, y + h * 0.30, x + w * 0.96, y + h * 0.98),
        ("r", x + w * 0.22, y + h * 0.60, x + w * 0.78, y + h * 0.98),
    ]
    for color, g in ((BLK, lw), (fill, 0)):
        for kind, a, b, c, e in parts:
            box = (a - g, b - g, c + g, e + g)
            (d.ellipse if kind == "e" else d.rectangle)(box, fill=color)


def _drop(d, x, y, size):
    r = size * 0.42
    d.ellipse((x - r, y + size - 2 * r, x + r, y + size), fill=BLU)
    d.polygon([(x - r * 0.92, y + size - r * 1.25), (x + r * 0.92, y + size - r * 1.25), (x, y)], fill=BLU)


def _flake(d, cx, cy, r):
    import math
    s = SS
    for k in range(3):
        a = k * math.pi / 3 + math.pi / 2
        dx, dy = math.cos(a) * r, math.sin(a) * r
        d.line((cx - dx, cy - dy, cx + dx, cy + dy), fill=BLU, width=int(3.2 * s))
        for t in (-1, 1):
            px, py = cx + dx * 0.55 * t, cy + dy * 0.55 * t
            for u in (-1, 1):
                b = a + u * 0.75 + (0 if t > 0 else math.pi)
                d.line((px, py, px + math.cos(b) * r * 0.38, py + math.sin(b) * r * 0.38), fill=BLU,
                       width=int(2.4 * s))
    d.ellipse((cx - 2.2 * s, cy - 2.2 * s, cx + 2.2 * s, cy + 2.2 * s), fill=BLU)


def draw_weather(kind):
    img = Image.new("RGBA", (WX_W * SS, WX_H * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    W, H, s = WX_W * SS, WX_H * SS, SS
    if kind == "sun":
        _sun(d, W / 2, H / 2, H * 0.22)
    elif kind == "partly":
        _sun(d, W * 0.62, H * 0.34, H * 0.17)
        _cloud(d, W * 0.06, H * 0.36, W * 0.70, H * 0.48, fill=WHT)
    elif kind == "cloud":
        _cloud(d, W * 0.06, H * 0.20, W * 0.88, H * 0.60)
    else:
        top, ch = H * 0.06, H * 0.52
        _cloud(d, W * 0.08, top, W * 0.84, ch, fill=GRAY_D if kind == "storm" else GRAY_L)
        base = top + ch + 6 * s
        if kind == "rain":
            for k, xx in enumerate((0.30, 0.50, 0.70)):
                _drop(d, W * xx, base + (k % 2) * 6 * s, 22 * s)
        elif kind == "drizzle":
            for k, xx in enumerate((0.30, 0.50, 0.70)):
                _drop(d, W * xx, base + (k % 2) * 8 * s, 13 * s)
        elif kind == "snow":
            for k, xx in enumerate((0.28, 0.50, 0.72)):
                _flake(d, W * xx, base + 13 * s + (k % 2) * 6 * s, 10 * s)
        elif kind == "storm":
            pts = [(0.58, 0.0), (0.18, 0.56), (0.47, 0.56), (0.34, 1.0), (0.84, 0.38), (0.55, 0.38), (0.74, 0.0)]
            bx, by, bw, bh = W * 0.32, base - 20 * s, W * 0.40, H - base + 18 * s
            d.polygon([(bx + px * bw, by + py * bh) for px, py in pts], fill=YEL, outline=BLK, width=int(3 * s))
        elif kind == "fog":
            for k, (a, b) in enumerate(((0.16, 0.84), (0.26, 0.74))):
                yy = base + (5 + 13 * k) * s
                d.rounded_rectangle((W * a, yy, W * b, yy + 5 * s), radius=2.5 * s, fill=BLK)
    return img.resize((WX_W, WX_H), Image.LANCZOS)


def weather_codes(img):
    """Comme to_codes, mais les gris deviennent une trame régulière noir / blanc."""
    w, h = img.size
    px = img.load()
    codes = []
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a < 110:
                codes.append(C_TRANSPARENT)
                continue
            k = a / 255
            r, g, b = r * k + 255 * (1 - k), g * k + 255 * (1 - k), b * k + 255 * (1 - k)
            if max(r, g, b) - min(r, g, b) < 40:
                v = (r + g + b) / 3 / 255
                codes.append(C_WHITE if v > (BAYER[y % 4][x % 4] + 0.5) / 16 else C_BLACK)
                continue
            ideal = {(255, 230, 0): C_YELLOW, (220, 30, 30): C_RED, (30, 80, 210): C_BLUE, (0, 0, 0): C_BLACK,
                     (255, 255, 255): C_WHITE}
            best = min(ideal, key=lambda c: (r - c[0]) ** 2 + (g - c[1]) ** 2 + (b - c[2]) ** 2)
            codes.append(ideal[best])
    return codes


WEATHER_ICONS = ["sun", "partly", "cloud", "fog", "drizzle", "rain", "snow", "storm"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--font-dir", default=os.path.join(os.path.dirname(__file__), "fonts"))
    ap.add_argument("--out", default=os.path.join(os.path.dirname(__file__), "..", "main", "assets_gen.h"))
    args = ap.parse_args()

    out = [
        "// Fichier généré par tools/gen_assets.py — ne pas modifier à la main.",
        "// Polices : Nunito et Lora Italique (SIL Open Font License 1.1), rendues en bitmaps 1 bit.",
        "#pragma once",
        '#include "gfx.h"',
        "",
    ]
    for name, fname, size, weight in FONTS:
        render_font(name, os.path.join(args.font_dir, fname), size, weight, out)
    emit_icon("icon_bolt", draw_bolt((34, 52)), out)
    emit_icon("icon_wifi_off", draw_wifi_off((64, 56)), out)
    emit_icon("icon_heart", draw_heart((72, 64)), out)
    for k in WEATHER_ICONS:
        img = draw_weather(k)
        emit_icon(f"icon_wx_{k}", img, out, weather_codes(img))
    out.append("static const tk_icon_t *const icon_wx[] = {")
    out.append("    " + ", ".join(f"&icon_wx_{k}" for k in WEATHER_ICONS) + ",")
    out.append("};")
    out.append("")

    with open(args.out, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")
    print("écrit", os.path.abspath(args.out))


if __name__ == "__main__":
    main()
