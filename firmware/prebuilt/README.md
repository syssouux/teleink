# Firmware précompilé (version 1.2.0)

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

Sous Windows, le cadre apparaît comme un port « USB-SERIAL CH340 » ; si la
connexion échoue, passez-le en mode téléchargement : bouton **Boot** maintenu,
appui sur **Reset**, puis relâcher **Boot**. Conseillé au premier flash :
*Erase Flash* avant *Program* (efface le firmware d'origine et ses données ;
le firmware Seeed se réinstalle depuis leur outil web).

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

## En ligne de commande

```sh
pip install esptool
esptool --chip esp32s3 -b 460800 write_flash --flash_mode dio --flash_freq 80m --flash_size 32MB \
  0x0 bootloader.bin 0x8000 partition-table.bin 0xf000 ota_data_initial.bin 0x20000 teleink.bin
```

Pour les mises à jour suivantes, seul `teleink.bin` change : elles peuvent se
faire à distance (voir `server/firmware/README.txt`).
