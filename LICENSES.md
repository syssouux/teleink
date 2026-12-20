# Licences des composants tiers

## Pilote d'écran et méthode de tramage — aitjcize/esp32-photoframe

`firmware/main/epd.c` (séquence d'initialisation du panneau 13,3") et la
méthode de tramage de l'appli s'inspirent de ce projet.

MIT License — Copyright (c) 2025 Wei-Ning Huang (AZ)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Brochage du reTerminal E1004 — Seeed-Projects/OSHW-reTerminal-Series-E-D

MIT License — Copyright (c) 2026 Seeed-Projects (même texte de licence que ci-dessus).

## cJSON — `firmware/components/tk_cjson`

MIT License — Copyright (c) 2009-2017 Dave Gamble and cJSON contributors
(texte complet dans `firmware/components/tk_cjson/LICENSE`).

## QR Code generator — `firmware/components/qrcodegen`

MIT License — Copyright (c) Project Nayuki (en-tête de `qrcodegen.c`).

## LittleFS — `firmware/components/esp_littlefs`

- esp_littlefs 1.22.3 (Brian Pugh) : MIT License — texte complet dans
  `firmware/components/esp_littlefs/LICENSE`.
- littlefs 2.11.3 (Arm Limited et contributeurs) : BSD 3-Clause License —
  texte complet dans `firmware/components/esp_littlefs/src/littlefs/LICENSE.md`.

## Météo — Open-Meteo

Prévisions fournies par [Open-Meteo.com](https://open-meteo.com) (API gratuite
pour un usage non commercial, sans clé). Données sous licence Creative Commons
Attribution 4.0 (CC BY 4.0) : l'attribution figure dans l'appli (réglages du
cadre et « À propos »).

## Appli — geolocator

Position du téléphone pour la météo : paquet Flutter geolocator (Baseflow),
MIT License.

## Décompression deflate — miniz (`tinfl`, ROM de l'ESP32-S3)

`firmware/main/inflate.c` appelle la routine `tinfl_decompress` gravée dans la
ROM de l'ESP32-S3 (aucun code copié). miniz : MIT License — Copyright (c)
2013-2014 RAD Game Tools and Valve Software, Copyright (c) 2010-2014 Rich
Geldreich and Tenacious Software LLC.

## Émojis — Twemoji, convertis dans `firmware/main/emoji.bin`

Graphismes Twemoji v17 (https://github.com/jdecked/twemoji), Copyright 2019
Twitter, Inc and other contributors, Copyright 2024 jdecked and other
contributors — licence Creative Commons Attribution 4.0 International
(CC BY 4.0, https://creativecommons.org/licenses/by/4.0/). Les dessins ont été
réduits à 48 px et convertis pour les 6 encres du panneau
(`firmware/tools/gen_emoji.py`).

## Polices Nunito et Lora — glyphes rendus dans `firmware/main/assets_gen.h`

- Nunito : Copyright 2014 The Nunito Project Authors
  (https://github.com/googlefonts/nunito) — `firmware/tools/fonts/OFL-Nunito.txt`.
- Lora : Copyright 2011 The Lora Project Authors
  (https://github.com/cyrealtype/Lora-Cyrillic), nom réservé « Lora » —
  `firmware/tools/fonts/OFL-Lora.txt`. Les fichiers de police ne sont pas
  modifiés ; le firmware n'en contient que des rendus en bitmaps.

Les deux sous SIL Open Font License 1.1 :

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font
creation efforts of academic and linguistic communities, and to
provide a free and open framework in which fonts may be shared and
improved in partnership with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded,
redistributed and/or sold with any software provided that any
reserved names are not used by derivative works. The fonts and
derivatives, however, cannot be released under any other type of
license. The requirement for fonts to remain under this license
does not apply to any document created using the fonts or their
derivatives.

DEFINITIONS
Font Software refers to the set of files released by the
Copyright Holder(s) under this license and clearly marked as such.
This may include source files, build scripts and documentation.

Reserved Font Name refers to any names specified as such after
the copyright statement(s).

Original Version refers to the collection of Font Software
components as distributed by the Copyright Holder(s).

Modified Version refers to any derivative made by adding to,
deleting, or substituting in part or in whole any of the components
of the Original Version, by changing formats or by porting the Font
Software to a new environment.

Author refers to any designer, engineer, programmer, technical
writer or other person who contributed to the Font Software.

PERMISSION & CONDITIONS
Permission is hereby granted, free of charge, to any person
obtaining a copy of the Font Software, to use, study, copy, merge,
embed, modify, redistribute, and sell modified and unmodified copies
of the Font Software, subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
   in Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
   redistributed and/or sold with any software, provided that each
   copy contains the above copyright notice and this license. These
   can be included either as stand-alone text files, human-readable
   headers or in the appropriate machine-readable metadata fields
   within text or binary files as long as those fields can be easily
   viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
   Name(s) unless explicit written permission is granted by the
   corresponding Copyright Holder. This restriction only applies to
   the primary font name as presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the
   Font Software shall not be used to promote, endorse or advertise
   any Modified Version, except to acknowledge the contribution(s)
   of the Copyright Holder(s) and the Author(s) or with their
   explicit written permission.

5) The Font Software, modified or unmodified, in part or in whole,
   must be distributed entirely under this license, and must not be
   distributed under any other license. The requirement for fonts to
   remain under this license does not apply to any document created
   using the Font Software.

TERMINATION
This license becomes null and void if any of the above conditions
are not met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED AS IS, WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL
THE COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR
CONSEQUENTIAL DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF THE USE OR INABILITY TO USE THE FONT
SOFTWARE OR FROM OTHER DEALINGS IN THE FONT SOFTWARE.
