#!/usr/bin/env python3
"""Image de présentation Google Play (1024×500) et icône 512×512.

Usage, depuis la racine du projet :
    python3 docs/store/banniere.py                      # photo par défaut (rendu de docs/apercu_rendu.jpg)
    python3 docs/store/banniere.py ma_photo.jpg         # une de vos photos, recadrée en 3:4 (portrait)

Nécessite Pillow (pip install pillow). Écrit docs/store/banniere-1024x500.png et
docs/store/icone-512.png.
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'docs' / 'store'
BG, FG, MUTED = (246, 242, 234), (43, 38, 34), (107, 98, 90)
INKS = [(26, 26, 26), (255, 255, 255), (232, 194, 0), (186, 50, 42), (40, 83, 160), (46, 125, 80)]
S = 4  # sur-échantillonnage des seuls masques arrondis


def rounded_mask(w, h, r):
    m = Image.new('L', (w * S, h * S), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, w * S - 1, h * S - 1), radius=r * S, fill=255)
    return m.resize((w, h), Image.LANCZOS)


def disc_mask(size, inset):
    m = Image.new('L', (size * S, size * S), 0)
    ImageDraw.Draw(m).ellipse((inset * S, inset * S, (size - inset) * S, (size - inset) * S), fill=255)
    return m.resize((size, size), Image.LANCZOS)


def font(size, weight):
    f = ImageFont.truetype(str(ROOT / 'firmware' / 'tools' / 'fonts' / 'Nunito.ttf'), size)
    try:
        f.set_variation_by_axes([weight])
    except (OSError, AttributeError):
        pass  # FreeType sans polices variables : graisse par défaut
    return f


def main():
    if len(sys.argv) > 1:
        photo = ImageOps.exif_transpose(Image.open(sys.argv[1])).convert('RGB')
    else:
        # Volet central de l'aperçu : rendu Spectra 6 simulé (600×800)
        photo = Image.open(ROOT / 'docs' / 'apercu_rendu.jpg').convert('RGB').crop((620, 50, 1220, 850))

    icon = Image.open(ROOT / 'app' / 'assets' / 'icon.png').convert('RGB')
    icon.resize((512, 512), Image.LANCZOS).save(OUT / 'icone-512.png')

    W, H = 1024, 500
    img = Image.new('RGB', (W, H), BG)

    # Cadre à droite : photo 3:4 dans un cadre sombre arrondi, ombre douce
    iw, ih, bz = 300, 400, 16
    ow, oh = iw + 2 * bz, ih + 2 * bz
    ox, oy = W - ow - 78, (H - oh) // 2
    sh = Image.new('L', (W // 4, H // 4), 0)
    ImageDraw.Draw(sh).rounded_rectangle(((ox + 10) // 4, (oy + 16) // 4, (ox + ow + 10) // 4, (oy + oh + 16) // 4),
                                         radius=6, fill=90)
    sh = sh.filter(ImageFilter.GaussianBlur(5)).resize((W, H), Image.BILINEAR)
    img.paste(Image.new('RGB', (W, H), (200, 190, 176)), (0, 0), sh)
    img.paste(Image.new('RGB', (ow, oh), FG), (ox, oy), rounded_mask(ow, oh, 22))
    img.paste(ImageOps.fit(photo, (iw, ih), Image.LANCZOS), (ox + bz, oy + bz))

    # Texte à gauche
    d = ImageDraw.Draw(img)
    x0 = 78
    img.paste(icon.resize((104, 104), Image.LANCZOS), (x0, 92), rounded_mask(104, 104, 24))
    d.text((x0 + 128, 100), 'TeleInk', font=font(84, 800), fill=FG)
    tf = font(38, 650)
    d.text((x0, 236), 'Vos photos sur le cadre', font=tf, fill=FG)
    d.text((x0, 284), 'e-ink couleur de vos proches', font=tf, fill=FG)
    d.text((x0, 348), 'Depuis la galerie, en un geste.', font=font(28, 600), fill=MUTED)

    # Les six encres du panneau
    ring, dot = disc_mask(32, 1), disc_mask(32, 3)
    for i, c in enumerate(INKS):
        cx, cy = x0 + 14 + i * 40, 420
        img.paste(Image.new('RGB', (32, 32), (205, 196, 184)), (cx - 16, cy - 16), ring)
        img.paste(Image.new('RGB', (32, 32), c), (cx - 16, cy - 16), dot)

    img.save(OUT / 'banniere-1024x500.png')
    print('Écrit :', OUT / 'banniere-1024x500.png', 'et', OUT / 'icone-512.png')


if __name__ == '__main__':
    main()
