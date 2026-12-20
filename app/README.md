# Appli TeleInk (Flutter — Android et iOS)

## Générer et lancer

Pré-requis : Flutter **3.38 ou plus** (Dart 3.10), Android Studio et/ou Xcode 16.

```sh
cd app
flutter create --org fr.pictureink --project-name teleink --platforms=android,ios .
flutter config --enable-swift-package-manager      # pour iOS
flutter pub get
dart run tool/configure_platforms.dart             # autorisations, partage, liens teleink://
dart run flutter_launcher_icons                    # icône de l'appli
flutter analyze
flutter test                                       # traitement d'image (tailles, gris, bandes blanches…)
flutter run
```

`flutter create .` ne touche pas au dossier `lib/` existant : il ajoute
seulement les projets `android/` et `ios/`. Le script
`tool/configure_platforms.dart` les complète (il peut être relancé sans risque) :

- Android : Bluetooth, position approximative (météo), réception des partages
  d'images (simple et multiple), liens `teleink://` ; Android 16 (API 36)
  visé, compilation contre l'API 37 (plugin Android Gradle ≥ 9.2.1, Gradle ≥
  9.4.1) et signature de publication lue dans `android/key.properties`
  (Google Play).
- iOS : textes d'autorisation Bluetooth/Photos/Position, schémas d'URL
  `teleink` et `ShareMedia-…`, App Group commun avec l'extension de partage.
- Les deux : **HTTPS uniquement** (une adresse `http://` saisie devient
  `https://`) ; le trafic en clair n'est pas autorisé.

**Google Play** (test interne pour la famille, puis publication) : suivre
[`docs/store/GOOGLE_PLAY.md`](../docs/store/GOOGLE_PLAY.md) — clé d'envoi,
construction, Play Console, réponses aux questionnaires, textes et images de la
fiche.

Sans les stores : déposez l'APK (`flutter build apk --release`) dans
`server/app/teleink.apk` ; le lien d'invitation et le QR code du cadre y
mènent automatiquement. Pour iPhone, TestFlight (lien dans `server/config.php`).

La politique de confidentialité est dans l'appli (Réglages → Confidentialité)
et en page web (`docs/store/confidentialite.html`) : garder les deux textes en
accord.

**iOS uniquement** : le menu « Partager → TeleInk » demande une extension de
partage à ajouter une fois dans Xcode (10 min) : suivre
[`ios_share_extension/README.md`](ios_share_extension/README.md). Sans elle,
l'appli fonctionne (bouton « Envoyer des photos » dans l'appli), seul le
raccourci depuis l'appli Photos manque.

## Parcours

- **Accueil** : liste des cadres (vignette de la photo affichée, batterie,
  WiFi perdu, dernière connexion, photos en attente). Bouton « Envoyer des photos ».
- **Ajouter un cadre** : « Configurer un cadre » (Bluetooth, sans code :
  l'appli se connecte au cadre le plus proche, qui bipe ; on choisit le WiFi,
  le nom, portrait ou paysage — ce téléphone devient **propriétaire** du
  cadre) ou « J'ai reçu une invitation » (en pratique on touche simplement le
  lien reçu : l'appli s'ouvre et ajoute le cadre en **invité** ; la saisie du
  code reste possible en secours).
- **Envoyer** (depuis la galerie via Partager, ou depuis l'appli) : volontairement
  simple. Recadrage au doigt (pincer pour zoomer, glisser pour cadrer, format
  portrait ou paysage, bouton « Entière » pour garder toute la photo), un
  **petit mot** facultatif par photo (80 caractères, émojis compris, affiché
  dans le bandeau du cadre ; la zone du bandeau est montrée sur le recadrage), choix des
  cadres (les habituels sont pré-cochés), et pour le propriétaire
  « Photo du jour » ou « Carrousel ». Pas de réglage de rendu ni d'aperçu :
  le traitement des couleurs est automatique. Le téléphone prépare chaque
  photo une seule fois, dans les deux sens (cadre en portrait, cadre en
  paysage) ; le serveur donne à chaque cadre la bonne version — avec des
  bandes blanches si le format de la photo ne correspond pas au cadre.
- **Page d'un cadre** : photo à l'écran, photos du jour à venir avec leur
  date d'affichage, carrousel (« 12 / 80 », grille chargée au fil du
  défilement), mémoire du cadre (interne ou carte SD), messages des photos,
  journal des réveils (batterie, charge), retrait d'une photo (le
  propriétaire : toutes ; un invité : les siennes), **« Inviter un proche »**
  (lien envoyé par WhatsApp, SMS, mail…).
- **Réglages du cadre** (propriétaire uniquement) : nom, sens (portrait /
  paysage, à l'envers), heure du rendez-vous quotidien, fuseau, carrousel
  (marche/arrêt, rythme de toutes les 6 h à chaque semaine — chaque jour par
  défaut —, ordre ou hasard), **bandeau** (messages des photos, date du jour,
  météo du jour : lieu cherché par nom via Open-Meteo ou position du
  téléphone), mémoire des photos (carte SD : état, formatage), icône
  batterie, mises à jour automatiques, aide au changement de WiFi.
- **Réglages de l'appli** : votre prénom (affiché avec vos photos), adresse
  du serveur. **Aucune adresse n'est préréglée** : l'appli la lit dans le
  cadre pendant la configuration Bluetooth (version famille du firmware), ou
  l'apprend d'un lien d'invitation ; sinon elle la demande (http/https
  détecté automatiquement).

La clé qui identifie le téléphone (propriétaire, « mes photos ») est générée
au premier lancement et gardée dans les préférences de l'appli. Après une
réinstallation, refaire « Configurer un cadre » (bouton du cadre maintenu 5 s)
rend la main sur le cadre, sans perdre ses photos.

## Organisation

```
lib/
  main.dart                 thème, réception des partages, liens teleink://
  models.dart               données du serveur
  services/api.dart         client HTTP de server/api.php
  services/app_state.dart   cadres enregistrés, préférences (shared_preferences)
  services/ble_setup.dart   appairage Bluetooth (universal_ble)
  services/places.dart      lieu de la météo : recherche Open-Meteo, position (geolocator)
  imaging/pipeline.dart     traitement + tramage Floyd-Steinberg Spectra 6, 2 sens (isolate)
  imaging/photo_loader.dart lecture HEIC/JPEG, rotation EXIF, réductions
  pages/…                   écrans
  widgets/common.dart       composants partagés
tool/configure_platforms.dart
ios_share_extension/        fichiers de l'extension de partage iOS
assets/                     icône
```

## Si `flutter analyze` signale quelque chose

Le code n'a pas pu être compilé dans l'environnement où il a été écrit (pas de
SDK Flutter) ; la syntaxe de chaque fichier et les API de chaque paquet ont été
vérifiées sur leurs sources (Flutter 3.38, universal_ble 3.1, share_plus 13,
receive_sharing_intent 1.9, app_links 7, flutter_image_compress 2.5,
image_picker 1.2, geolocator 14). Une éventuelle erreur restante sera ponctuelle (nom de
paramètre, import) : copiez le message d'erreur, la correction est rapide.
