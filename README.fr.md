# TeleInk — cadre photo familial e-ink couleur

*[English version](README.md)*

Un cadre **Seeed reTerminal E1004** (13,3", Spectra 6, 1200 × 1600) chez les
grands-parents ; toute la famille y envoie des photos depuis son téléphone.
Le cadre se connecte **une fois par jour** et tient des mois sur sa batterie.

```
 Téléphone (appli TeleInk)           Serveur PHP (HTTPS)                    Cadre E1004 (ESP32-S3)
 ─────────────────────────           ─────────────────────────              ──────────────────────
 Galerie → Partager → TeleInk  ──►   pile « photo du jour » par cadre  ◄── WiFi 1×/jour (ou bouton)
 recadrage, petit mot (facult.)      carrousel (liste), réglages           photo du jour + carrousel
 tramage 6 couleurs, 2 sens          donne à chaque cadre le sens          en flash (~90) ou sur SD
 propriétaire / invités              qui lui correspond                    → défile sans WiFi (≥ 6 h)
 appairage Bluetooth (WiFi)  ──────────────────────────────────────────►  bandeau : mot, date, météo
                                                    Open-Meteo  ◄──────── prévisions du jour (HTTPS)
```

![Écrans du cadre](docs/ecrans_cadre.png)

![Bandeau : message, date, météo](docs/bandeau.png)

![Pictogrammes météo et émojis sur les 6 encres](docs/meteo_emojis.png)

## Ce que fait le système

| Objectif | Où c'est fait |
|---|---|
| Un identifiant par écran, jamais affiché : l'appli le récupère en Bluetooth | firmware (`store.c`) + appli |
| **Propriétaire** = le téléphone qui a installé le cadre : lui seul règle le cadre (nom, sens, heure, carrousel, icône batterie, mises à jour) et gère le carrousel | serveur (`owners`) + appli |
| **Invités** (lien reçu) : envoient des photos, retirent les leurs | serveur + appli |
| 1 connexion par jour ; boutons du cadre : ← / → photo précédente / suivante sans WiFi, « rafraîchir » = synchronisation tout de suite | serveur (`logic.php`) + firmware |
| **Afficher sur le cadre** une photo choisie du carrousel (n° de chaque photo dans l'appli) ; **modifier le message** d'une photo déjà envoyée | appli + serveur + firmware 1.3 |
| Plusieurs cadres par appli, plusieurs personnes par cadre | appli (liste locale) + serveur |
| Invitation par WhatsApp / SMS / mail : un lien qui ouvre l'appli et ajoute le cadre (sinon : page d'installation de l'appli) | appli → `join.php` → appli |
| Icône batterie faible, éclair en charge, bandeau « batterie vide » | firmware (`ui.c`) |
| **WiFi perdu** : petite icône WiFi barrée, le cadre continue (carrousel compris) ; nouveau WiFi = appui long 5 s | firmware |
| **Remise à zéro** : bouton maintenu 10 s → tout est effacé, ici et sur le serveur | firmware + serveur + appli |
| Écrans du cadre épurés : illustration en couleurs pures + une phrase, aucun code | firmware (`ui.c`, `tools/gen_artwork.py`) |
| Configuration sans code : le téléphone se connecte au cadre le plus proche, qui bipe | firmware (`ble_prov.c`) + appli |
| Plusieurs photos envoyées = **pile** : une nouvelle photo du jour, dans l'ordre | serveur |
| **Carrousel gardé dans le cadre** : ~90 photos en flash interne (LittleFS), des milliers si une **carte microSD** est insérée (elle prend le relais) ; il les fait défiler au rythme choisi (6 h au moins, 24 h par défaut), sans WiFi ; une photo du jour passe devant puis le rejoint | firmware (`photos.c`, `main.c`) + serveur |
| **Petit mot** facultatif avec chaque photo, **émojis compris**, affiché sur le cadre avec le prénom de l'expéditeur | appli + serveur + firmware (`emoji.c`) |
| **Bandeau blanc en bas** (options du cadre) : message de la photo, date du jour, météo du jour (lieu cherché par nom ou position du téléphone) | firmware (`ui.c`, `weather.c`) + appli |
| Liaisons chiffrées (HTTPS, adresse `pages-perso.free.fr` ; les anciennes adresses Free en clair sont converties d'elles-mêmes) et **mises à jour du firmware signées** (RSA-3072), téléchargées par un lien signé et limité dans le temps | firmware + serveur + appli |
| **Serveur familial fermé** : aucune adresse préréglée dans l'appli ; la version famille du firmware donne l'adresse à l'appli en Bluetooth et porte un code d'inscription, la version publique n'a ni l'un ni l'autre | firmware + serveur + appli |
| **Modération** : conditions d'utilisation acceptées avant le premier envoi, « Signaler » sur chaque photo, le propriétaire bloque un expéditeur, l'administrateur traite les signalements sur `admin.php` | appli + serveur |
| Garde-fous du serveur : taille maximale des envois (700 Ko par photo, 250 Ko par vignette), limites par connexion (5 nouveaux cadres et 500 photos par jour), adresses IP jamais enregistrées | serveur |
| Galerie → Partager → TeleInk → choix des cadres → c'est envoyé | appli (Android direct, iOS via extension) |
| Une seule photo pour des cadres portrait **et** paysage : le téléphone la prépare dans les deux sens, le serveur donne à chaque cadre la bonne (bandes blanches si le format ne colle pas) | appli + serveur |
| Floyd-Steinberg sur le téléphone, rendu « vibrant » pour Spectra 6, sans réglage | appli (`imaging/pipeline.dart`) |

![Rendu](docs/apercu_rendu.jpg)

Le traitement d'image (sur le téléphone, automatique) : recadrage au doigt
(format portrait 3:4 ou paysage 4:3, zoom), rééchantillonnage en lumière
linéaire, retouche dans l'espace Oklab (niveaux automatiques, netteté, courbe
en S, saturation + vibrance qui épargne la peau et les gris), compression vers
la vraie plage du panneau et adaptation à son blanc, puis Floyd-Steinberg en
serpentin sur les **couleurs mesurées** des 6 encres. Les zones grises sont
tramées en noir et blanc seulement (pas de « bruit » rouge/vert dans les gris).
Le résultat est produit deux fois — cadre en portrait et cadre en paysage — et
compressé (≈ 150 à 450 Ko chacun).

## Mise en route (dans l'ordre)

1. **Serveur** — copier `server/` sur l'hébergement : voir [server/README.md](server/README.md).
2. **Firmware** — flasher le cadre depuis le navigateur avec les binaires de
   la page *Releases* du dépôt (version publique : l'appli donne l'adresse du
   serveur pendant la configuration), voir
   [firmware/prebuilt/](firmware/prebuilt/README.md) ; ou compiler avec
   ESP-IDF, y compris une version « famille » avec votre serveur et votre code
   d'inscription gravés : [firmware/README.md](firmware/README.md).
3. **Appli** — générer les projets Android/iOS et installer : voir [app/README.md](app/README.md) ;
   publication sur Google Play (test interne pour la famille) :
   [docs/store/GOOGLE_PLAY.md](docs/store/GOOGLE_PLAY.md).
4. Allumer le cadre → il affiche « Bonjour ! » (et un petit QR code pour
   télécharger l'appli) → dans l'appli, à côté du cadre : « Ajouter un cadre »
   → « Configurer un cadre » → le cadre bipe → choisir le WiFi, le nom, portrait
   ou paysage → le cadre affiche son écran d'accueil. Ce téléphone devient le
   **propriétaire** du cadre. L'appli n'a aucun serveur préréglé : avec la
   version famille, elle lit l'adresse dans le cadre ; avec la version
   publique, elle la demande (options avancées).
5. « Inviter un proche » dans la page du cadre → WhatsApp, SMS… Le proche
   touche le lien : l'appli s'ouvre et le cadre est ajouté (en invité). Le
   lien contient l'adresse du serveur : l'appli du proche la retient pour
   la suite, sans rien saisir.

Le Bluetooth n'est allumé que pendant la configuration (premier démarrage ou
bouton maintenu 5 s) et s'éteint au bout de 15 minutes : allumé en permanence,
il viderait la batterie en quelques jours.

## Utilisation au quotidien

- **Envoyer** : dans la galerie, sélectionner une ou plusieurs photos →
  Partager → TeleInk → recadrer si besoin (pincer pour zoomer, glisser) →
  les cadres habituels sont déjà cochés → Envoyer. Le propriétaire choisit en
  plus « Photo du jour » ou « Carrousel ».
- **Photo du jour** : affichée au rendez-vous quotidien (heure réglable), une
  par jour dans l'ordre d'envoi, puis elle rejoint le carrousel.
- **Petit mot** : à l'envoi, une ligne facultative sous chaque photo
  (« Joyeux anniversaire Papi ! 🎂 »), émojis compris. Le cadre l'affiche dans
  son bandeau en italique, avec le prénom de l'expéditeur ; les émojis sont
  dessinés en couleurs (Twemoji adaptés aux 6 encres).
- **Carrousel** (propriétaire) : environ 90 photos gardées dans le cadre (des
  milliers avec une carte microSD), qui en change toutes les 6 h, 12 h, chaque
  jour (par défaut), tous les 2 jours ou chaque semaine, dans l'ordre ou au
  hasard. Les plus anciennes laissent la place aux nouvelles.
- **Bandeau du bas** (réglages du cadre) : message des photos, date du jour,
  météo du jour (icône, mini / maxi) pour une ville ou la position du
  téléphone. Pas d'heure : l'écran couleur met une vingtaine de secondes à se
  redessiner et le cadre dort entre deux photos — une horloge viderait la
  batterie en quelques semaines.
- **Carte microSD** (facultative) : insérée dans le cadre, elle prend le relais
  de la mémoire interne (FAT32 ; sinon « Formater la carte SD » dans l'appli).
- **Sur le cadre** (firmware 1.3) : **→** photo suivante, **←** photo
  précédente du carrousel, sans WiFi (≈ 25 s le temps de redessiner l'écran ;
  en mode « au hasard », ← revient vraiment aux photos d'avant). **Rafraîchir**
  : synchronisation tout de suite — photo du jour en attente, photo demandée
  dans l'appli, nouveaux réglages et messages ; sinon l'écran ne change pas.
- **Dans l'appli** : touchez une photo du carrousel → « Afficher sur le
  cadre » (elle s'affiche à la prochaine synchronisation ; « rafraîchir » sur
  le cadre pour la voir tout de suite), « Modifier le message ». Chaque photo
  du carrousel porte son numéro (ordre du mode « dans l'ordre »).
- **WiFi perdu** (nouvelle box, mot de passe changé) : le cadre affiche une
  petite icône WiFi barrée et continue d'afficher ses photos. Pour lui donner
  le nouveau WiFi : bouton maintenu 5 s jusqu'au double bip, puis « Configurer
  un cadre » dans l'appli. Il garde son identifiant, ses réglages et ses photos.
- **Repartir de zéro** (cadre donné, revendu, ou tout recommencer) : bouton
  maintenu **10 s** — double bip à 5 s, on continue d'appuyer — jusqu'aux
  trois bips descendants. Le cadre prévient le serveur (qui efface ses photos,
  son propriétaire et ses invités), efface ses photos (flash, et dossier
  `teleink/` de la carte SD — le reste de la carte n'est pas touché), son WiFi
  et ses réglages, puis redémarre sur « Bonjour ! » avec un **nouvel
  identifiant**. Dans les applis qui le suivaient, il apparaît « remis à zéro »
  (à retirer). Relâcher entre 5 et 10 s = simple changement de WiFi.
- **Sens du cadre** : réglages du cadre → Portrait / Paysage (+ « à l'envers »).
  Les photos déjà envoyées suivent : le cadre télécharge l'autre version.
- **Batterie** : icône discrète en haut à droite sous 15 %, éclair quand il
  est branché ; sous 3,35 V, bandeau « Batterie vide » puis arrêt propre.

## Contenu du dépôt

```
firmware/   ESP-IDF 6.0 (C) — compile sans avertissement, binaire signé ≈ 2,1 Mo
server/     PHP 7.4 → 8.5, sans base de données (fichiers JSON) + tests
app/        Flutter 3.38+ (Android et iOS) : code Dart, script de config, icône
docs/       PROTOCOLE.md (API + Bluetooth), images
LICENSES.md licences des composants tiers
```

## État des vérifications

- Firmware : compilé avec ESP-IDF 6.0.3 pour l'ESP32-S3, **zéro avertissement**,
  binaire signé ; écrans et bandeau rendus et contrôlés sur PC (images
  ci-dessus) ; stockage des photos testé sur PC (ajout, ordre, index de
  secours, fichiers orphelins, copie flash → SD, 1 500 photos).
  La version 1.2 tourne sur un vrai E1004 (flash, configuration Bluetooth,
  synchronisation, affichage) ; les boutons et « Afficher sur le cadre » de
  la 1.3 restent à essayer sur l'appareil : voir la liste de contrôle dans
  `firmware/README.md`.
- Serveur : suite de tests de bout en bout (`server/tests/test_api.py`) —
  pile, carrousel, propriétaire / invités, boutons, photo demandée, messages
  modifiés, orientation, bandeau, fuseau horaire, carte SD, anciennes données,
  liens OTA signés, remise à zéro, tailles maximales, limites par connexion,
  HTTPS : tout passe.
- Appli : `flutter analyze` sans erreur ni avertissement, `flutter test`
  réussi, bundle de publication compilé avec Flutter 3.50.3.
- Tramage : algorithme validé sur photos réelles par une réplique exacte
  (images ci-dessus).

## Licences et crédits

Code TeleInk : licence MIT (fichier `LICENSE`). Textes complets des licences tierces : [LICENSES.md](LICENSES.md). Dépendances : pilote d'écran et méthode de tramage
inspirés de [aitjcize/esp32-photoframe](https://github.com/aitjcize/esp32-photoframe) (MIT),
brochage d'après Seeed (MIT), polices Nunito et Lora (SIL OFL 1.1), émojis
Twemoji (CC BY 4.0), cJSON (MIT),
QR Code generator de Nayuki (MIT), esp_littlefs (MIT) et littlefs (BSD-3),
universal_ble (BSD-3), geolocator (MIT), paquets Flutter (BSD/MIT/Apache).
Météo : [Open-Meteo.com](https://open-meteo.com) (données CC BY 4.0).

**Fichiers privés**, à ne jamais publier (le `.gitignore` les écarte déjà) :
votre clé de signature (`firmware/keys/*.pem`), votre version famille
(`firmware/sdkconfig.famille`, modèle : `sdkconfig.famille.example`), et dans
`server/config.php` déployé : `register_code` et `admin_token`. Pour l'appli :
`app/android/key.properties` et la clé d'envoi `*.jks`.

**Clé de signature du firmware** : à générer vous-même (voir
`firmware/keys/README.md`). Les binaires des *Releases* sont signés avec la
clé de l'auteur : un cadre flashé avec eux n'accepte, à distance, que les
mises à jour publiées ici ; avec votre propre clé, compilez et flashez votre
propre firmware.
