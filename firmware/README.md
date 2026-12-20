# Firmware TeleInk — Seeed reTerminal E1004

ESP-IDF pur (pas d'Arduino) : binaire signé d'environ 2,1 Mo (polices et
émojis compris) sur une partition de 3 Mo, démarrage rapide, sommeil profond
entre deux réveils.

## Flasher sans compiler

Les binaires prêts à l'emploi (version publique) sont dans la page
*Releases* du dépôt ; [`prebuilt/README.md`](prebuilt/README.md) explique
comment les flasher (navigateur ou esptool).

## Deux versions : publique et famille

- **Publique** (`idf.py build`) : aucun serveur gravé. À la configuration
  Bluetooth, l'appli donne l'adresse de son serveur (saisie une fois, ou
  apprise par un lien d'invitation). Sans adresse, le cadre répond
  `no_server` et l'appli la demande.
- **Famille** : `sdkconfig.famille` (à créer depuis `sdkconfig.famille.example`)
  grave l'adresse du serveur familial et son
  **code d'inscription** (`register_code` de `server/config.php`). L'appli lit
  l'adresse dans le cadre (Bluetooth), personne n'a rien à saisir ; le serveur
  refuse tout nouveau cadre qui n'a pas le code. Fichier privé, comme la clé.

```sh
idf.py -B build-famille -D SDKCONFIG=build-famille/sdkconfig \
       -D SDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.famille" build
```

Les deux versions sont signées avec la même clé : pour les mises à jour à
distance, déposez sur le serveur familial le `teleink.bin` de la version
famille (un cadre déjà inscrit garde de toute façon son adresse).

## Compiler et flasher

Pré-requis : [ESP-IDF 6.0](https://docs.espressif.com/projects/esp-idf/fr/latest/esp32s3/get-started/)
(compilé et vérifié avec la 6.0.3 ; une 5.4/5.5 devrait aussi convenir).
Aucune bibliothèque à télécharger : cJSON, le générateur de QR code et
LittleFS (esp_littlefs 1.22.3 + littlefs 2.11.3) sont inclus dans `components/`.

La clé privée de signature doit être présente avant le build (voir
[`keys/README.md`](keys/README.md)) : `keys/teleink_signing_key.pem`.

```sh
cd firmware
idf.py set-target esp32s3        # une seule fois
idf.py build                     # produit build/teleink.bin, signé
idf.py -p /dev/ttyACM0 flash monitor     # Windows : -p COM5, macOS : /dev/cu.usbmodem*
```

- Le cadre passe l'essentiel de son temps en sommeil profond : son port USB
  disparaît alors. Appuyez sur un bouton juste avant de flasher, ou mettez-le
  en mode téléchargement (bouton BOOT maintenu à la mise sous tension, voir
  la documentation Seeed du reTerminal E1004).
- Le premier flash remplace le firmware d'origine Seeed (récupérable depuis
  le site de Seeed si besoin). Il doit se faire par USB, table de partitions
  comprise (`idf.py flash` ou les binaires de `prebuilt/`) : la partition
  `photos` (≈ 26 Mo) n'existe pas sur un cadre neuf, et une mise à jour à
  distance ne change jamais la table de partitions.
- Adresse du serveur gravée : `idf.py menuconfig` → *TeleInk* (vide dans la
  version publique, voir ci-dessus). Une fois configuré, le cadre garde
  l'adresse reçue. Il vérifie les certificats HTTPS avec le magasin de
  certificats racine d'ESP-IDF.
  Une ancienne adresse Free en clair (`http://<login>.free.fr/…`, donnée par
  une vieille appli ou gardée d'une version précédente) est remplacée d'elle-même
  par `https://<login>.pages-perso.free.fr/…` (`server_url.c`).

## Fonctionnement

1. **Premier démarrage** (ou bouton maintenu 5 s jusqu'au double bip) :
   illustration + « Bonjour ! Ouvrez l'appli TeleInk à côté du cadre », avec
   un petit QR code vers la page d'installation de l'appli (`app.php`).
   Bluetooth actif 15 minutes, **sans code** : quand le téléphone se connecte,
   le cadre émet un double bip. L'appli envoie le WiFi choisi ; le cadre se
   connecte, s'enregistre sur le serveur et affiche son écran d'accueil
   (illustration + nom du cadre). Aucun identifiant n'est affiché : l'appli
   le lit en Bluetooth.
   Sécurité : pendant ces 15 minutes, un téléphone à portée pourrait
   configurer le cadre avant vous. Risque jugé négligeable pour un usage
   familial.
2. **Chaque jour à l'heure choisie** (07:00 par défaut, fuseau du cadre) :
   WiFi → `device_sync` → s'il y a une **photo du jour**, téléchargement de la
   variante de son orientation (compressée, ≈ 150 à 450 Ko, CRC-32 vérifié) →
   prévisions météo (Open-Meteo, si l'option est active) → mise à jour du
   **carrousel** gardé en mémoire (photos ajoutées ou retirées par le
   propriétaire) → affichage (≈ 25 s pour un écran Spectra 6) → sommeil profond.
3. **Carrousel, sans WiFi** : le cadre se réveille au rythme choisi dans
   l'appli (toutes les 6 h … chaque semaine, chaque jour par défaut), prend la
   photo suivante (ou une au hasard) dans sa mémoire, l'affiche et se rendort.
   Une photo du jour reste affichée jusqu'au rendez-vous suivant, puis rejoint
   le carrousel.
4. **Boutons du devant** (appui court) :
   - **→ / ←** (GPIO3 / GPIO4) : photo suivante / précédente du carrousel,
     **sans WiFi**. En mode « au hasard », un historique des 24 dernières
     photos (mémoire RTC) permet à ← de revenir vraiment en arrière et à →
     de repartir vers les suivantes déjà vues. Moins de deux photos en
     mémoire : synchronisation, comme « rafraîchir ».
   - **Rafraîchir** (GPIO5) : synchronisation immédiate (raison `refresh`) :
     photo demandée dans l'appli (`pick`), sinon photo du jour en attente,
     réglages et messages à jour. Rien de nouveau : petit bip, l'écran ne
     change pas.
   Un changement de photo à la main relance le délai du carrousel.
5. **Entre deux rendez-vous** : réveils très courts sans WiFi qui recalent
   l'horloge sur le RTC PCF8563 (la minuterie de l'ESP32 dérive de plusieurs
   minutes par jour) et mettent à jour l'icône de charge.
6. **WiFi perdu** (ou serveur injoignable) : le cadre garde sa photo, ajoute
   une petite icône « WiFi barré » et continue son carrousel. Nouvel essai
   1 h plus tard, puis à chaque rendez-vous quotidien ; un appui sur
   « rafraîchir » réessaie tout de suite (bip grave en cas d'échec) ; les
   flèches font toujours défiler le carrousel. Le Bluetooth ne s'ouvre **pas** tout seul : pour donner un
   nouveau WiFi, bouton maintenu 5 s puis « Configurer un cadre » dans l'appli.
7. **Remise à zéro** : bouton maintenu 10 s (double bip à 5 s, on continue)
   → LED allumée, le cadre demande au serveur de l'oublier (`device_reset`,
   si le WiFi répond : photos, propriétaires, invités), reformate la flash des
   photos, vide le dossier `teleink/` de la carte SD (rien d'autre sur la
   carte), efface la NVS (WiFi, réglages, identifiant, clé, météo) → trois bips
   descendants → redémarrage sur « Bonjour ! » avec un nouvel identifiant.
   Sans WiFi à ce moment-là, l'ancien cadre reste sur le serveur (sans
   appareil derrière) ; le propriétaire peut le retirer de son appli.

### Photos : flash interne ou carte microSD

Les photos sont des fichiers `<racine>/<1re lettre>/<id>.<p|l>` (deflate brut,
230 à 330 Ko pour une photo tramée), avec un index `index.bin` (ordre,
CRC-32, message, prénom) réécrit de façon atomique (`index.tmp` puis
renommage) : une coupure de courant laisse toujours un index valide, et les
fichiers orphelins sont supprimés à la synchronisation suivante.

- **Flash interne** : partition `photos` (≈ 26 Mo) en **LittleFS**, conçu
  pour résister aux coupures et répartir l'usure : environ 90 photos.
- **Carte microSD** (facultative, FAT32, même bus SPI que le panneau, coupée
  hors des accès) : cherchée à chaque synchronisation. Si elle est lisible,
  elle **prend le relais** (dossier `teleink/`) : des milliers de photos ; les
  photos déjà en flash y sont recopiées sans retéléchargement. Retirée, le
  cadre revient à sa flash interne. Une carte exFAT (64 Go et plus) est
  signalée « illisible » dans l'appli, qui propose de la formater en FAT32.

Si toute la liste du carrousel ne tient pas, le cadre garde les photos les
plus récentes. Les téléchargements d'un réveil sont limités à 150 s (15 min
sur secteur) : une grande carte se remplit en quelques jours. La photo
affichée est toujours relue depuis la mémoire : un changement d'icône ou de
bandeau ne demande aucun téléchargement.

### Bandeau du bas

Si le propriétaire l'active, une bande blanche est dessinée sous la photo
(par-dessus son bas) : le **message** de la photo et le prénom de
l'expéditeur, la **date** du jour (heure locale calculée avec le décalage
horaire envoyé par le serveur, passage à l'heure d'été compris) et la
**météo** du jour (pictogramme et températures mini / maxi en bleu / rouge).
Les prévisions (7 jours) sont demandées à Open-Meteo une fois par jour et
gardées en NVS : le carrousel peut afficher la météo du jour sans WiFi. Le
bandeau est redessiné au rendez-vous quotidien si la date ou la météo ont
changé. Polices : **Nunito** (textes, date, températures) et **Lora italique**
(messages, comme un mot écrit à la main), toutes deux libres (SIL OFL) ; elles
couvrent le latin (Latin-1 et Latin étendu A). Les **émojis** des messages
sont dessinés en couleurs : ~1 950 émojis Twemoji (visages, cœurs, animaux,
drapeaux, familles…) convertis pour les 6 encres et embarqués dans le firmware
(430 Ko) ; les teintes de peau sont rendues avec l'émoji de base. Pas d'horloge : chaque mise à jour de l'écran couleur dure
une vingtaine de secondes, une horloge viderait la batterie en quelques semaines.

## Batterie

| Situation | Affichage |
|---|---|
| ≤ 15 % (réglage « Si faible ») | icône batterie rouge en haut à droite |
| branché, en charge | icône + éclair (vérification toutes les 30 min sur secteur) |
| < 3,35 V | bandeau « Batterie vide — Rechargez en USB-C puis appuyez sur un bouton » |
| < 3,30 V | arrêt complet (seul un bouton le réveille) |

L'icône est rafraîchie au réveil suivant : pas d'interruption « chargeur
branché » câblée sur ce modèle. Sur secteur, le cadre se réveille toutes les
30 minutes pour mettre l'éclair à jour.

Autonomie : un cycle WiFi + affichage coûte de l'ordre de 1 mAh ; le reste
dépend du courant de veille réel de la carte (à mesurer sur votre exemplaire)
et de la qualité du WiFi (chaque seconde de connexion compte). Avec un
changement par jour, comptez plusieurs mois, probablement plus d'un an.
Le carrousel ne coûte pas de WiFi, mais chaque changement de photo est un
affichage complet : c'est pourquoi il ne descend pas sous 6 h.

## Écrans et illustration

Les écrans d'accueil et de configuration utilisent une illustration dessinée
directement avec les 6 encres (aplats francs + dégradés en trame régulière),
générée par `tools/gen_artwork.py` en deux versions (portrait et paysage),
compressée (≈ 25 Ko chacune) et décompressée par la ROM de l'ESP32-S3.
Pour la changer : modifier le script, ou remplacer `main/art_*.bin.z` par
n'importe quelle image 1200 × 1600 / 1600 × 1200 convertie au même format
(4 bits/pixel, codes du panneau, deflate brut).

## Orientation

Le réglage « Sens du cadre » de l'appli (portrait / paysage, et « à l'envers »)
indique de combien le cadre est tourné (sens horaire) par rapport au sens
natif du panneau. Les écrans du firmware
(accueil, messages, icônes) suivent ce réglage. Chaque photo existe en deux
versions préparées par le téléphone (cadre en portrait, cadre en paysage) ;
le serveur indique au cadre laquelle utiliser (`variant`). Passer de portrait
à paysage fait simplement télécharger l'autre version des photos au réveil
suivant ; un retournement (0° ↔ 180°) est fait par le cadre lui-même.

## Mises à jour à distance (OTA)

1. Incrémenter `TK_FW_CODE` (et `TK_FW_VERSION`) dans `main/version.h`, compiler
   (le build signe `build/teleink.bin` avec `keys/teleink_signing_key.pem`).
2. Copier `build/teleink.bin` dans `server/firmware/` et créer `manifest.json`
   (voir `manifest.example.json`).
3. Chaque cadre dont l'option « Mises à jour automatiques » est active
   s'installe la nouvelle version au réveil suivant. Si elle ne parvient pas à
   joindre le serveur au premier démarrage, le cadre revient tout seul à
   l'ancienne version.

**Signature** : le firmware exige que toute mise à jour soit signée avec la
même clé RSA-3072 que lui (option ESP-IDF « Require signed app images », sans
secure boot matériel : aucun eFuse n'est brûlé, le cadre reste reflashable par
USB). Un serveur piraté ou une connexion détournée ne peuvent donc pas
installer un autre logiciel. Perdre la clé, c'est perdre les mises à jour à
distance (il faudra reflasher par USB).

## Organisation du code

| Fichier | Rôle |
|---|---|
| `main.c` | cycle de vie : réveils, appairage, synchronisation, carrousel, sommeil |
| `board.c` | broches, boutons, LED, buzzer, RTC PCF8563, batterie (ADC + chargeur SY6974B) |
| `epd.c` | pilote du panneau 13,3" (deux contrôleurs, moitiés gauche/droite) |
| `gfx.c`, `ui.c`, `assets_gen.h` | dessin, texte UTF-8 (polices Nunito et Lora italique), QR codes, écrans et icônes |
| `emoji.c`, `emoji.bin` | ~1 950 émojis Twemoji pour les 6 encres (générés par `tools/gen_emoji.py`) |
| `art_portrait.bin.z`, `art_landscape.bin.z` | illustration des écrans (générée par `tools/gen_artwork.py`) |
| `ble_prov.c` | service Bluetooth d'appairage (NimBLE) |
| `net.c`, `api.c`, `ota.c` | WiFi, API du serveur, mise à jour |
| `store.c` | réglages (NVS), identifiant |
| `server_url.c` | passage en HTTPS des anciennes adresses Free |
| `photos.c` | photos : LittleFS (flash interne) ou carte microSD (FAT32), index atomique |
| `weather.c` | prévisions Open-Meteo (HTTPS), gardées en NVS |
| `inflate.c` | CRC-32 et décompression deflate (ROM de l'ESP32-S3, zlib sur PC) |
| `components/esp_littlefs` | LittleFS (MIT / BSD-3), copie réduite de esp_littlefs 1.22.3 |
| `keys/` | clé privée de signature (jamais dans le dépôt) |
| `tools/gen_assets.py`, `tools/fonts/` | régénère `assets_gen.h` (polices, icônes, pictogrammes météo) |

Le protocole Bluetooth et l'API sont décrits dans `docs/PROTOCOLE.md`.

## Premier essai sur le vrai cadre : liste de contrôle

Ce firmware a été compilé et ses écrans vérifiés sur PC, mais pas encore sur
un E1004. Au premier flash, `idf.py monitor` affiche tout le déroulé. Points à
observer :

1. **Écran** : l'écran « Bonjour ! » s'affiche net, sans moitié décalée ni
   inversée (deux contrôleurs). Si une moitié est décalée : `epd.c`, ordre
   d'envoi CS / CS1.
2. **Sens** : si l'image apparaît la tête en bas quand le cadre est posé
   normalement, cocher simplement « À l'envers » dans les réglages du cadre
   (les photos suivront).
3. **Carrousel** : envoyer 3 photos en « Carrousel » et régler « Toutes les
   6 heures » ; le journal série doit montrer leur téléchargement au réveil
   suivant, puis un changement toutes les 6 h sans connexion WiFi.
4. **WiFi perdu** : éteindre la box, appuyer sur le bouton → bip grave, icône
   WiFi barrée, photo suivante ; rallumer la box → l'icône disparaît au
   rendez-vous suivant (ou à un nouvel appui).
5. **Carte SD** : insérer une carte FAT32, appuyer sur le bouton → le journal
   série indique « photos sur la carte SD » et la copie des photos ; l'appli
   affiche « Carte microSD » dans les réglages du cadre. Vérifier aussi qu'un
   affichage suit sans souci (bus SPI partagé avec le panneau).
6. **Bandeau** : activer date et météo, envoyer une photo avec un petit mot →
   bande blanche en bas avec le message, le prénom, la date et la météo.
7. **Version famille** : configurer le cadre avec une appli neuve (aucun
   serveur réglé) → l'adresse apparaît d'elle-même dans les options
   avancées (« Donnée par le cadre »). Version publique sur le serveur
   familial → refus « Serveur privé ».
8. **Boutons** : → et ← changent de photo sans WiFi (journal : « bouton → »),
   « rafraîchir » synchronise ; dans l'appli, « Afficher sur le cadre » puis
   « rafraîchir » → la photo demandée s'affiche, et « Modifier le message »
   puis « rafraîchir » → le bandeau est redessiné. Un appui réveille le cadre
   (bip + LED), 5 s → configuration
   (double bip) ; connexion de l'appli → double bip aigu ; 10 s → remise à
   zéro (trois bips), le cadre revient sur « Bonjour ! » et l'appli affiche
   « Cadre remis à zéro ».
9. **Batterie** : la tension affichée dans le journal de l'appli doit être
   cohérente (≈ 3,7–4,2 V) ; sinon ajuster le facteur du pont diviseur dans
   `board.c` (`board_read_power`).
10. **Charge** : brancher l'USB-C → l'éclair apparaît au réveil suivant
   (≤ 30 min) ou tout de suite après un appui sur un bouton.
