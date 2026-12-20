#!/usr/bin/env python3
"""Écrit docs/store/confidentialite.html à partir du texte de l'appli
(app/lib/pages/privacy_page.dart), avec le nom et l'adresse de contact.

Usage, depuis la racine du projet :
    python3 docs/store/confidentialite.py "Prénom Nom" contact@exemple.fr

Sans arguments, laisse [VOTRE NOM] et [VOTRE E-MAIL] à remplacer.
"""
import html
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / 'app' / 'lib' / 'pages' / 'privacy_page.dart'
OUT = ROOT / 'docs' / 'store' / 'confidentialite.html'

WHO = ('L’appli est publiée par un particulier, qui administre aussi le serveur TeleInk familial. '
       'Son nom et son adresse de contact figurent sur la fiche de l’appli (Google Play, App Store).')
ASK = ('Pour toute autre demande (accès, rectification, effacement, opposition), écrivez à l’adresse de '
       'contact de la fiche de l’appli. Vous pouvez aussi vous adresser à la CNIL (cnil.fr).')


def main():
    name = sys.argv[1] if len(sys.argv) > 1 else '[VOTRE NOM]'
    mail = sys.argv[2] if len(sys.argv) > 2 else '[VOTRE E-MAIL]'
    src = SRC.read_text(encoding='utf-8')
    updated = re.search(r"static const updated = '([^']+)'", src).group(1)
    body = src[src.index('static const sections'):src.index('];\n\n  @override')]
    sections = []
    for m in re.finditer(r"\('([^']+)', \[(.*?)\]\)", body, re.S):
        paras = [''.join(re.findall(r"'([^']*)'", pm.group(1)))
                 for pm in re.finditer(r"((?:'[^']*'\s*)+),", m.group(2), re.S)]
        sections.append((m.group(1), paras))
    texts = [p for _, ps in sections for p in ps]
    if WHO not in texts or ASK not in texts:
        sys.exit('Texte de privacy_page.dart modifié : mettre à jour WHO et ASK dans ce script.')
    contact = f'<a href="mailto:{html.escape(mail)}">{html.escape(mail)}</a>' if '@' in mail else html.escape(mail)
    fix = {
        WHO: f'L’appli est publiée par {html.escape(name)}, particulier, qui administre aussi le serveur '
             f'TeleInk familial. Contact : {contact}.',
        ASK: 'Pour toute autre demande (accès, rectification, effacement, opposition), écrivez à '
             f'{contact}. Vous pouvez aussi vous adresser à la <a href="https://www.cnil.fr">CNIL</a>.',
    }
    out = []
    for title, ps in sections:
        out.append(f'  <h2>{html.escape(title)}</h2>')
        for p in ps:
            out.append('  <p>' + fix.get(p, html.escape(p, quote=False)) + '</p>')
    page = f'''<!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>TeleInk — Confidentialité</title>
<!-- Produit par docs/store/confidentialite.py à partir de app/lib/pages/privacy_page.dart.
     À héberger n'importe où en HTTPS ; son adresse va dans la fiche Google Play. -->
<style>
  :root {{ --bg: #f6f2ea; --fg: #2b2622; --muted: #6b625a; --accent: #2853a0; }}
  @media (prefers-color-scheme: dark) {{ :root {{ --bg: #1d1a17; --fg: #efe9e1; --muted: #a89f95; --accent: #8fb0ee; }} }}
  body {{ margin: 0; background: var(--bg); color: var(--fg);
         font: 17px/1.55 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }}
  main {{ max-width: 720px; margin: 0 auto; padding: 32px 16px 48px; }}
  h1 {{ font-size: 1.7rem; margin: 0 0 4px; }}
  h2 {{ font-size: 1.15rem; margin: 28px 0 6px; }}
  p {{ margin: 8px 0; }}
  .muted {{ color: var(--muted); font-size: .95rem; }}
  a {{ color: var(--accent); }}
</style>
</head>
<body>
<main>
  <h1>TeleInk — Confidentialité</h1>
  <p class="muted">Mise à jour : {html.escape(updated)}</p>
{chr(10).join(out)}
</main>
</body>
</html>
'''
    OUT.write_text(page, encoding='utf-8')
    print('Écrit :', OUT)


if __name__ == '__main__':
    main()
