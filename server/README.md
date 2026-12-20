# Serveur TeleInk (PHP)

Aucune base de données : chaque cadre est un dossier dans `data/screens/<code>/`
(état en JSON protégé ; pour chaque photo, ses deux versions compressées
— cadre en portrait, cadre en paysage — et une vignette).
Fonctionne sur les pages perso Free, un hébergement mutualisé ou un Raspberry Pi.

## Installation (pages perso Free)

1. Copier **tout le dossier** `server/` par FTP dans un dossier `teleink/` de
   votre espace (ex. `ftpperso.free.fr`, dossier racine → `teleink/`).
2. Ouvrir `https://monsite.pages-perso.free.fr/teleink/` dans un navigateur : la page
   de diagnostic vérifie la version de PHP (7.4 minimum, 8.x conseillé), le
   droit d'écriture du dossier `data/` et les tailles d'envoi autorisées.
3. L'adresse affichée en bas de cette page est celle du serveur. Personne
   n'a à la saisir dans la famille : les cadres flashés avec la version
   famille la donnent à l'appli en Bluetooth, et les liens d'invitation la
   contiennent.

**HTTPS chez Free** : les pages perso sont accessibles en HTTPS à l'adresse
`https://<login>.pages-perso.free.fr/` (et non `https://<login>.free.fr`) ;
dans ces exemples, le login est `monsite`. Photos, codes et clés circulent
ainsi chiffrés. L'ancienne adresse `http://monsite.free.fr/…` (en
clair) n'est plus jamais utilisée : l'appli et le cadre la remplacent
d'eux-mêmes par `https://monsite.pages-perso.free.fr/…` (cadres et
téléphones déjà configurés compris), les pages web ouvertes par l'ancienne
adresse (invitation, installation, diagnostic) sont redirigées vers HTTPS, et
les liens d'invitation sont toujours donnés en HTTPS.

`config.php` : base_url (détection automatique par défaut), heure et fuseau
par défaut des nouveaux cadres, tailles maximales des envois et limites par
connexion (ci-dessous), taille maximale de la pile (100 photos en
attente) et du carrousel (`carousel_max` = 80 photos en mémoire interne,
`carousel_max_sd` = 1 000 avec une carte microSD dans le cadre ; au-delà la
plus ancienne est retirée), liens de téléchargement de l'appli, palette perçue
du panneau. Chaque photo occupe ≈ 0,7 Mo sur le serveur (deux versions +
vignette) : 1 000 photos ≈ 700 Mo.

## Pages web

- `app.php` — **installer l'appli** : c'est la cible du petit QR code affiché
  par le cadre pendant sa configuration. Déposez le fichier Android dans
  `app/teleink.apk` (il est proposé automatiquement) et/ou indiquez un lien
  Play Store / App Store / TestFlight dans `config.php`.
- `join.php?id=…` — **invitation** (le lien envoyé par « Inviter un proche ») :
  ouvre l'appli TeleInk qui ajoute aussitôt le cadre. Sur Android, si l'appli
  n'est pas installée, le navigateur bascule tout seul sur `app.php`
  (réglage `app_android_package`).
- `index.php` — diagnostic de l'hébergement.

Chaque envoi de photo fait environ 1 Mo (deux versions compressées de 150 à
450 Ko + vignette). Tailles maximales (`config.php`) : **700 Ko** par version
(`max_photo_kb` ; une image tramée en 6 couleurs ne dépasse jamais ≈ 630 Ko,
aucune vraie photo n'est donc refusée) et **250 Ko** pour la vignette
(`max_thumb_kb`) ; un envoi plus gros est refusé d'emblée (413), avant
d'être enregistré. L'appli connaît ces limites (réponse du serveur) et allège
la vignette si besoin. Il faut `upload_max_filesize` ≥ 700 Ko et
`post_max_size` ≥ 1,7 Mo : la page de diagnostic le vérifie.
Le serveur ne fait aucun calcul d'image : il vérifie les fichiers reçus et
donne à chaque cadre la version de son orientation.

## Propriétaire et invités

- Le **propriétaire** est le téléphone qui a configuré le cadre en Bluetooth :
  l'appli transmet sa clé (32 caractères aléatoires, générés à l'installation)
  au cadre, qui la donne au serveur à son enregistrement. Seul le
  propriétaire peut changer les réglages, ajouter des photos directement au
  carrousel et retirer n'importe quelle photo. Jusqu'à 5 téléphones peuvent
  être propriétaires (chaque nouvelle configuration Bluetooth en ajoute un).
- Les **invités** (lien « Inviter un proche ») envoient des photos du jour et
  peuvent retirer celles qu'ils ont envoyées.
- L'appli s'identifie par l'en-tête `X-TeleInk-App` (ou le paramètre `app=`
  pour les hébergeurs qui filtrent les en-têtes) ; le serveur n'en garde que
  l'empreinte SHA-256.

## Sécurité (volontairement simple)

- Le **code du cadre** (10 caractères, ≈ 50 bits) donne accès à l'envoi de
  photos. Il n'est jamais affiché sur le cadre ; il circule dans les liens
  d'invitation. Les essais de codes au hasard sont freinés.
- Le **cadre** s'authentifie avec une clé secrète générée à son premier
  démarrage (stockée hachée sur le serveur) : personne d'autre ne peut se
  faire passer pour lui.
- `data/` est protégé par `.htaccess` et par une ligne `<?php exit ?>` en tête
  de chaque fichier JSON (inexploitable même si `.htaccess` est ignoré).
- `firmware/` aussi : le cadre télécharge ses mises à jour par un lien
  `api.php` signé pour lui et valable une heure, jamais par l'adresse du
  fichier (la version famille contient le code d'inscription). Voir
  `firmware/README.txt`.
- Supprimer un cadre : effacer son dossier `data/screens/<CODE>/` (ou bouton
  du cadre maintenu 10 s).
- **Serveur familial fermé** : avec `register_code` rempli dans `config.php`,
  seuls les nouveaux cadres qui présentent ce code (version famille du
  firmware, `firmware/sdkconfig.famille`) peuvent s'inscrire ; les autres
  reçoivent « Serveur privé… » (403). Les cadres déjà inscrits et les invités
  ne sont pas concernés. Vide = serveur ouvert. Ne publiez pas `config.php`
  avec le code.
- **Photos signalées** : chaque membre d'un cadre peut signaler une photo
  depuis l'appli. Le propriétaire voit un drapeau dessus (il peut la retirer
  ou bloquer l'expéditeur) ; toi, tu les traites sur
  `https://…/teleink/admin.php`, avec la clé `admin_token` de `config.php`
  (retirer la photo, ou classer le signalement). `report_email` : adresse
  prévenue à chaque signalement (facultatif, via la fonction `mail()` de
  l'hébergeur). Journal : `data/reports.php` (500 derniers).
- **Limites par connexion** (adresse IP), si l'adresse du serveur circule :
  5 nouveaux cadres par jour (`limit_new_frames` ; un cadre déjà connu qui
  change de WiFi ne compte pas) et 500 photos envoyées par jour
  (`limit_uploads`). Au-delà : réponse 429 avec le délai d'attente, affiché
  par l'appli (« réessayez dans 5 h »). Une adresse IPv6 compte pour son /64
  (un foyer). Les adresses ne sont jamais enregistrées : seulement une
  empreinte (HMAC avec un secret propre au serveur, `data/secret.php`),
  oubliée en fin de période. Derrière un frontal, la dernière adresse
  publique de `X-Forwarded-For` est prise ; la page de diagnostic affiche
  l'adresse vue par le serveur. En 4G/5G, plusieurs abonnés peuvent partager
  une adresse : les limites restent larges pour cette raison.

## Règles d'affichage (lib/logic.php)

1. Le cadre se connecte une fois par jour à l'heure choisie (fuseau du cadre).
2. Les photos envoyées forment une **pile** par cadre : une **photo du jour**
   par rendez-vous, dans l'ordre d'envoi. Une fois affichée, elle rejoint le
   carrousel.
3. Le **carrousel** (80 photos, 1 000 avec une carte SD) est gardé dans la
   mémoire du cadre, qui le fait défiler lui-même au rythme choisi (toutes les
   6 h … chaque semaine, chaque jour par défaut), dans l'ordre ou au hasard,
   sans WiFi. Le serveur ne fait que lui transmettre la liste à jour à chaque
   rendez-vous (format compact, messages compris).
4. Boutons du cadre (firmware 1.3) : ← / → font défiler le carrousel sans
   WiFi ; « rafraîchir » synchronise tout de suite (photo demandée dans
   l'appli avec « Afficher sur le cadre », sinon photo du jour en attente).
   Avec les firmwares 1.0 à 1.2, l'unique usage des boutons reste « photo
   suivante » (raison `button`).
5. Aucune photo : écran d'accueil (illustration + nom du cadre).
6. Bandeau du bas (réglages du propriétaire) : message des photos (80
   caractères au plus), date, météo d'un lieu (latitude / longitude ; c'est le
   cadre qui interroge Open-Meteo). Le serveur transmet aussi le décalage
   horaire du fuseau du cadre et son prochain changement (heure d'été).
7. Carte SD : le cadre déclare sa mémoire à chaque synchronisation ; le
   propriétaire peut demander son formatage depuis l'appli.

## Mises à jour du firmware

Voir `firmware/README.txt` dans ce dossier.

## Tests

```sh
python3 tests/test_api.py      # lance php -S sur un dossier temporaire
```

Couvre : enregistrement et propriétaire, droits des invités, pile, créneaux
quotidiens (heure de Paris), bouton, passage de la pile au carrousel, limite du
carrousel, accusé perdu, version paysage, suppression, OTA, pages web,
protection des données, tailles maximales, limites par connexion (IPv4 et
IPv6), passage en HTTPS de l'ancienne adresse Free, remise à zéro.

L'API complète est décrite dans `docs/PROTOCOLE.md`.
