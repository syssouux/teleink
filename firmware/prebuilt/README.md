# Firmware précompilé (version 1.3.0)

Pour flasher le cadre sans installer ESP-IDF. Les 4 fichiers sont dans
l'archive `teleink-firmware-<version>.zip` de la page *Releases* du dépôt
(compilés avec ESP-IDF 6.0.3, sommes de contrôle dans `SHA256SUMS`).

C'est la **version publique** : aucun serveur gravé. À la configuration
Bluetooth, l'appli donne l'adresse de votre serveur (saisie une fois, ou
apprise par un lien d'invitation). Une version « famille », avec votre serveur
et votre code d'inscription gravés, se compile (voir `firmware/README.md`).

`teleink.bin` est **signé** (RSA-3072) avec la clé de l'auteur : un cadre
flashé avec ces binaires n'accepte à distance que les mises à jour signées
avec cette même clé (celles des *Releases*). Avec votre propre clé, compilez
votre firmware. Les 4 fichiers sont nécessaires au premier flash.

## Depuis le navigateur (Chrome ou Edge, sans rien installer)

1. Ouvrir https://espressif.github.io/esptool-js/ et brancher le cadre en USB-C
   (appuyer sur un de ses boutons s'il dort : le port n'apparaît qu'éveillé).
2. *Connect*, choisir le port, puis ajouter les 4 fichiers aux adresses :

| Adresse | Fichier |
|---|---|
| `0x0` | `bootloader.bin` |
| `0x8000` | `partition-table.bin` |
| `0xf000` | `ota_data_initial.bin` |
| `0x20000` | `teleink.bin` |

3. *Program*, puis débrancher/rebrancher ou appuyer sur un bouton.

## En ligne de commande (le plus fiable, Windows compris)

1. `pip install esptool` ; le port est « USB-SERIAL CH340K (COMx) » dans le
   Gestionnaire de périphériques.
2. Mode téléchargement à la main : **Boot** maintenu, appui sur **Reset**,
   puis relâcher **Boot** (l'écran ne change pas).
3. Aussitôt, depuis le dossier des 4 fichiers (`-e` efface toute la mémoire
   avant d'écrire ; `--before no-reset` : esptool ne redémarre pas la puce,
   ce qui la ferait sortir du mode téléchargement) :

```sh
esptool --chip esp32s3 -p COM4 --before no-reset -b 115200 write-flash -e \
  0x0 bootloader.bin 0x8000 partition-table.bin 0xf000 ota_data_initial.bin 0x20000 teleink.bin
```

4. À la fin, appuyer sur **Reset**.

## Mise à jour à distance (cadre déjà en 1.1 ou plus)

Seul `teleink.bin` change : déposez-le sur le serveur, dans `firmware/`, avec
un `manifest.json` (voir `server/firmware/README.txt`). Chaque cadre dont
l'option « Mises à jour automatiques » est active l'installe à son réveil
suivant (bouton « rafraîchir » pour le faire tout de suite).
