# Protocoles TeleInk

## Identifiants

| | Format | Exemple |
|---|---|---|
| Code du cadre | 10 caractères base32 Crockford (`0-9 A-Z` sans `I L O U`) ; jamais affiché sur le cadre, transmis par Bluetooth ou dans les liens d'invitation | `7KQ2MXH9WD` |
| Clé du cadre | 32 caractères hexadécimaux, générée par le cadre, stockée hachée (SHA-256) | — |
| Clé d'appli | 32 caractères hexadécimaux, générée à l'installation de l'appli, stockée hachée côté serveur | — |
| Photo | 12 caractères base32 | `KWC48TP21F98` |

Toutes les liaisons passent en HTTPS (serveur par défaut
`https://monsite.pages-perso.free.fr/teleink`, Open-Meteo). Une ancienne
adresse Free `http(s)://<login>.free.fr/…` (en clair seulement chez Free) est
réécrite en `https://<login>.pages-perso.free.fr/…` par l'appli, le cadre et le
serveur (liens), sauf `www`, `ftpperso` et autres services de Free. Les mises à jour
du firmware sont signées (RSA-3072, schéma Secure Boot V2 sans secure boot
matériel) : un cadre refuse une image signée avec une autre clé que la sienne.

**Propriétaire** : la clé d'appli transmise au cadre pendant la configuration
Bluetooth (`owner`) est enregistrée par `device_register` dans la liste
`owners` du cadre (5 au plus, la plus récente en tête). Réinstaller l'appli
change la clé : il suffit de refaire « Configurer un cadre » (bouton maintenu
5 s) pour redevenir propriétaire.

## Format des images

Image native du panneau : 1200 × 1600, 4 bits/pixel (960 000 octets), pixel
de gauche dans le quartet haut ; codes 0 noir, 1 blanc, 2 jaune, 3 rouge,
5 bleu, 6 vert. Transportée et stockée compressée en **deflate brut**
(RFC 1951, sans en-tête zlib), ≈ 150 à 450 Ko.

Chaque photo existe en deux **variantes**, préparées par le téléphone :

- `p` : cadre en portrait (vue 1200 × 1600, rotation 0°) ;
- `l` : cadre en paysage (vue 1600 × 1200, tournée de 90° dans le sens horaire
  dans l'image native).

Le serveur donne à chaque cadre la variante de son orientation (`p` pour 0° et
180°, `l` pour 90° et 270°) ; les cadres « à l'envers » (180°/270°) retournent
eux-mêmes l'image. La zone recadrée remplit l'écran si son format est proche
(moins de 8 % perdus), sinon elle est affichée entière avec des bandes blanches.

## API HTTP (`server/api.php?a=<action>`)

Réponses JSON `{"ok": true, …}` ou `{"ok": false, "error": "message", "code": "…"}`.

### Côté cadre (en-têtes `X-TeleInk-Id` / `X-TeleInk-Key`, répétés dans le corps JSON `id` / `key` pour les hébergeurs qui filtrent les en-têtes)

| Action | Corps | Réponse |
|---|---|---|
| `device_register` | `id, key, model, w, h, fw, fw_code, owner, code` | `ok, id, join_url` ; 409 si le code existe avec une autre clé ; 403 `register_closed` si le serveur a un code d'inscription (`register_code`) et que ce nouveau cadre ne l'a pas (version publique du firmware) ; 429 `rate_limited` au-delà de 5 nouveaux cadres par jour et par connexion |
| `device_sync` | `reason` (`boot`/`timer`/`refresh` — bouton « rafraîchir », firmware 1.3 — ou `button` — bouton unique des firmwares 1.0 à 1.2), `mv, pct, plugged, charging, rssi, fw, fw_code, shown_key, shown_flags, fails`, `storage {medium: flash\|sd, sd: none\|ok\|unreadable, count, total_mb, used_mb}`, `sd_format_done` | voir ci-dessous |
| `device_ack` | `image` (id ou `welcome`), `show_key` | `ok` — valide l'affichage (la photo du jour quitte la pile et rejoint le carrousel) |
| `device_image&img=…&v=p\|l` | — | la variante demandée, compressée |
| `device_firmware&screen=…&f=…&exp=…&sig=…` | — | le firmware proposé par `device_sync` (lien HMAC du serveur, 1 h) ; 403 si le lien est modifié ou expiré. Le dossier `firmware/` n'est jamais servi directement |
| `device_reset` | `id, key` | `ok` — remise à zéro (bouton 10 s) : le serveur efface le cadre (photos, vignettes, propriétaires, invités) ; ensuite toute requête sur ce code répond 404 `unknown_screen` (l'appli affiche « Cadre remis à zéro ») |

Réponse de `device_sync` :

```
now, next_wake_s, next_daily_s,
show: {type: "image", id, key, url, zsize, crc32,     photo du jour à afficher
       caption, sender}                                (message et prénom pour le bandeau)
    | {type: "welcome", key}                           écran d'accueil (aucune photo)
    | {type: "carousel", advance: bool}                le cadre choisit dans sa mémoire
    | {type: "keep"},
variant: "p" | "l",
carousel: {enabled, order: "sequential"|"random", every_min (≥ 360),
           items: [[id, zsize, crc32], [id, zsize, crc32, caption, sender], …]},
                                                       liste complète, compacte, dans l'ordre
screen: {name, rotation, battery_icon, refresh_time,
         show_date, show_caption, weather: {lat, lon} | null},
tz: {offset, next, next_offset},                       décalage horaire (s) et prochain changement
sd_format: <horodatage> | 0,                           formatage de la carte SD demandé
ota: {code, version, url} | null   (url : api.php?a=device_firmware&screen=…&f=…&exp=…&sig=…, signé pour ce cadre, valable 1 h)
```

`show.key` = `<photo>:<p|l>` (ou `welcome:…`) : le cadre ne télécharge et
n'affiche que si la clé diffère de celle déjà à l'écran. Le changement n'est
comptabilisé qu'à l'accusé (`device_ack`) ; si l'accusé se perd, la clé
`shown_key` envoyée au réveil suivant fait foi. Une coupure WiFi pendant le
téléchargement ne fait donc pas sauter de photo.

**Carrousel côté cadre** : à chaque synchronisation, le cadre aligne sa
mémoire flash sur `carousel.items` (supprime ce qui n'y est plus, télécharge
ce qui manque, vérifie taille et CRC-32), dans un budget de 150 s par réveil.
Il change ensuite de photo tout seul toutes les `every_min` minutes, sans
WiFi ; il signale la photo affichée via `shown_key` au rendez-vous suivant.
Une photo du jour reste à l'écran jusqu'au rendez-vous suivant (le carrousel
reprend ensuite). `advance` demande de passer tout de suite à la suivante
(raison `button` des anciens firmwares, ou photo affichée retirée ; avec
`refresh`, le cadre garde sa photo : les flèches ← / → font défiler le
carrousel sans WiFi). Le message (`caption`) d'une photo déjà en mémoire peut
changer (« Modifier le message ») : le cadre met son index à jour et redessine
le bandeau si la photo est à l'écran. Si toute la liste ne tient pas dans sa
mémoire, le cadre garde les photos les plus récentes. Une carte microSD
insérée prend le relais de la flash interne ; les photos déjà en flash y sont
copiées sans retéléchargement. Avec `sd_format`, le cadre formate la carte en
FAT32 puis renvoie l'horodatage dans `sd_format_done`.

**Bandeau et météo** : le cadre dessine lui-même le bandeau (message, date
locale calculée avec `tz`, météo). Si `screen.weather` est donné, il interroge
une fois par jour Open-Meteo en HTTPS
(`api.open-meteo.com/v1/forecast?latitude=…&longitude=…&daily=weather_code,temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=7`)
et garde les 7 jours de prévisions : le carrousel affiche la météo du jour sans WiFi.

`show.type = "image"` est envoyé au rendez-vous quotidien (heure
`refresh_time` dans le fuseau du cadre), à un appui sur le bouton, ou si
l'écran n'affiche pas encore de photo. `show.type = "pick"` (mêmes champs
`id, key, url, zsize, crc32, caption, sender`) : photo du carrousel demandée
dans l'appli (`image_show`), envoyée seulement aux firmwares ≥ 1.3.0
(`fw_code` ≥ 130) ; elle passe avant la pile, sauf au rendez-vous quotidien
d'une photo du jour. Le cadre l'affiche, la confirme par `device_ack` (la
demande est close) et le carrousel reprend à partir d'elle. Le prochain réveil est
`next_daily_s` (le cadre corrige la dérive de son horloge avec l'heure
`now` du serveur).

### Côté appli (paramètre `screen=<code>` ; en-tête `X-TeleInk-App: <clé d'appli>`)

| Action | Qui | Paramètres | Effet |
|---|---|---|---|
| `ping` | tous | — | `{service: "teleink", version, upload_limits: {photo, thumb}}` (octets) |
| `screen` | tous | — | vue complète du cadre (ci-dessous) |
| `screen_update` | propriétaire | JSON : `name, rotation (0/90/180/270), refresh_time ("HH:MM"), timezone (IANA), carousel, carousel_order (sequential/random), carousel_every (360, 720, 1440, 2880, 10080 minutes), battery_icon (low/always/never), ota, show_date, show_caption, weather, weather_lat, weather_lon, weather_place` ; action `sd_format: true` | réglages validés un par un ; 403 `not_owner` sinon |
| `upload` | tous | multipart : `p`, `l` (variantes compressées ≤ 700 Ko, 960 000 octets une fois décompressées), `thumb` (JPEG ≤ 250 Ko ; limites de `config.php`, 413 `too_large` au-delà, envoi complet ≤ 1,7 Mo ; 429 `rate_limited` au-delà de 500 photos par jour et par connexion), `sender`, `caption` (≤ 80 caractères, ≤ 180 octets, émojis compris), `dest` (`queue` \| `carousel`) | `queue` : ajoute à la pile (409 `queue_full` au-delà de 100) ; `carousel` (propriétaire) : ajoute au carrousel ; au-delà de la capacité (80, ou 1 000 avec carte SD), la plus ancienne (hors photo affichée) est retirée |
| `image_delete&img=…` | propriétaire, ou auteur de la photo | — | retire la photo et ses fichiers |
| `image_show&img=…` | propriétaire, ou auteur de la photo | JSON : `cancel` (facultatif) | « Afficher sur le cadre » : la photo (du carrousel) s'affiche à la prochaine synchronisation ; une nouvelle demande remplace la précédente ; 409 `fw_too_old` (firmware < 1.3.0), 409 `not_in_carousel` |
| `image_caption&img=…` | propriétaire, ou auteur de la photo | JSON : `caption` (≤ 80 caractères, ≤ 180 octets ; `""` efface) | nouveau message ; le cadre le reprend à sa synchronisation suivante |
| `image_report&img=…` | tous (clé d'appli obligatoire), sauf l'auteur | JSON : `reason` (`inappropriate`, `privacy`, `other`), `note` (≤ 300 caractères) | noté sur la photo (une fois par appli) et dans le journal `data/reports.php` traité sur `admin.php` ; e-mail à `report_email` s'il est réglé |
| `sender_block&img=…` | propriétaire | — | bloque l'expéditeur de la photo (empreinte de sa clé d'appli) : toutes ses photos sont retirées, et toute requête de son appli sur ce cadre répond 403 `blocked` |
| `sender_unblock` | propriétaire | JSON : `id` (de la liste `blocked`) | débloque |
| `thumb&img=…` | tous | — | vignette (JPEG) |

Vue `screen` : `id, model, width, height, fw, is_owner, has_owner,
settings{…}, carousel_max, upload_limits{photo, thumb}, palette{black, white, yellow, red, blue, green:
[r,g,b]}, join_url, current, can_show (firmware ≥ 1.3.0), show_request{id, t} | null,
queue[ids], carousel[ids], images[{id,
created_at, sender, caption, mine, shown_count, last_shown_at, queued,
queue_position, show_at, in_carousel, carousel_number (1 = la plus ancienne), thumb_url, reports (propriétaire seulement),
reported_by_me, can_block}], blocked[{id, name, t}] (propriétaire seulement), status{last_sync_at,
next_wake_at, next_daily_at, battery_mv, battery_pct, plugged, charging, rssi,
fails, last_reason, storage{…}, sd_format_pending}, history[{t, r, show, pct, chg}]`.

`show_at` est l'heure d'affichage estimée d'une photo de la pile (créneaux
quotidiens successifs, changements d'heure compris). `mine` : photo envoyée
avec cette clé d'appli. `fails` : rendez-vous manqués d'affilée (WiFi perdu).

### Adresse du serveur

Ni l'appli ni la version publique du firmware n'ont d'adresse préréglée. L'appli
prend, dans l'ordre : l'adresse que donne le cadre en Bluetooth (version
famille, ou cadre déjà configuré), sinon la sienne (apprise avec le premier
cadre ajouté, par exemple par un lien d'invitation, qui contient l'adresse),
sinon elle la demande. Elle vérifie une adresse saisie (`ping`) avant de la
transmettre au cadre.

### Liens

- Invitation : `join.php?id=<code>` (page web) → ouvre `teleink://join?id=<code>&server=<url>` ;
  sur Android `intent://join?…#Intent;scheme=teleink;package=…;S.browser_fallback_url=<app.php>;end`
  (installe l'appli si elle manque). L'appli ajoute le cadre sans confirmation, en invité.
- Installation de l'appli : `app.php` (QR code de l'écran de configuration).
- `teleink://setup?ble=TeleInk-XXXXX` : ouvre la configuration sur ce cadre précis.

## Appairage Bluetooth (BLE, NimBLE)

Annonce : nom `TeleInk-` + 5 premiers caractères du code ; UUID de service
dans la réponse au scan. Actif 15 minutes, une connexion à la fois.

Service `7e1e0001-5c1a-4e6b-9f3d-2a7c4b8e9d10` :

| Caractéristique | UUID | Accès | Contenu |
|---|---|---|---|
| INFO | `7e1e0002-…` | lecture | `{"id","model","fw","w","h","server"}` — `server` : adresse gardée par le cadre, ou gravée (version famille) ; vide pour un cadre neuf en version publique |
| WIFI | `7e1e0003-…` | lecture | réseaux vus par le cadre `[{"s":ssid,"r":rssi,"a":0\|1}]` |
| CONFIG | `7e1e0004-…` | écriture (avec réponse) | morceaux : octet 0 = drapeaux (bit 0 premier, bit 1 dernier), puis JSON `{"ssid","pass","server","name","owner"}` |
| STATUS | `7e1e0005-…` | lecture + notification | `{"st","id","msg"}` |

États `st` : `waiting` → `received` → `connecting` → `registering` → `ok`
(le cadre coupe le Bluetooth 4 s plus tard), ou un échec : `wifi_auth`,
`wifi_notfound`, `wifi_fail`, `server_fail` (avec le message du serveur, ex.
« Serveur privé… »), `no_server` (ni l'appli ni le cadre ne connaissent
d'adresse), `bad_json` — le cadre attend
alors une nouvelle configuration.

Pas de code d'appairage : le Bluetooth n'est ouvert que 15 minutes, à la
demande (premier démarrage ou bouton maintenu 5 s — jamais automatiquement
quand le WiFi est perdu), et le cadre émet un double bip quand un téléphone
s'y connecte. L'appli choisit d'elle-même le cadre le plus proche (signal
nettement le plus fort) et ne demande de choisir que si plusieurs cadres sont
à égale distance.

## Remise à zéro

Bouton maintenu 10 s : le cadre appelle `device_reset` (si le WiFi répond),
efface ses photos (flash reformatée ; sur la carte SD, seul `teleink/` est
vidé), puis toute sa NVS (WiFi, réglages, code et clé), et redémarre. Au
démarrage suivant il génère un **nouveau** code et une nouvelle clé : les
anciens liens d'invitation ne mènent plus nulle part, et l'appli du nouveau
propriétaire l'ajoute par « Configurer un cadre » comme un cadre neuf.

## WiFi perdu

Si la synchronisation échoue (WiFi absent, mot de passe changé, serveur
injoignable), le cadre garde ce qu'il affiche, ajoute une petite icône WiFi
barrée dans un coin et continue son carrousel avec les photos en mémoire. Il
réessaie une heure plus tard, puis à chaque rendez-vous quotidien ; un appui
sur « rafraîchir » réessaie tout de suite (bip grave si c'est encore
impossible) ; les flèches ← / → font défiler le carrousel sans WiFi. L'icône disparaît à la première
synchronisation réussie.
