# Publier TeleInk sur Google Play — d'abord pour la famille

Le parcours : un compte Play Console, l'appli en **test interne** (jusqu'à 100
personnes, sans examen de Google, disponible en quelques minutes), la famille
l'installe depuis le Play Store et reçoit les mises à jour toute seule. Une
publication publique pourra venir plus tard (section 9).

Fichiers de ce dossier :

| Fichier | Pour |
|---|---|
| `confidentialite.html` | politique de confidentialité à mettre en ligne (son adresse va dans la Play Console) |
| `icone-512.png` | icône de la fiche (512 × 512) |
| `banniere-1024x500.png` | image de présentation (1024 × 500) ; `banniere.py` la refait avec une de vos photos |

## 0. Il te faut

- Flutter 3.38 ou plus, et Android Studio avec **Android 17 (API 37)** installé
  (Android Studio → *Settings* → *Languages & Frameworks* → *Android SDK*) :
  l'appli est compilée contre l'API 37 (exigée par le plugin de partage) et
  vise l'API 36. Dans l'onglet *SDK Tools*, mettre aussi à jour *Android SDK
  Command-line Tools*.
- Un compte Google pour la Play Console, une carte bancaire (25 $, une seule
  fois), une pièce d'identité, et un téléphone Android pour la vérification
  (appli *Google Play Console*).
- L'adresse du compte Google (Gmail) de chaque membre de la famille sur Android.

## 1. Préparer le projet (une fois)

```sh
cd app
flutter create --org fr.pictureink --project-name teleink --platforms=android,ios .
dart run tool/configure_platforms.dart
dart run flutter_launcher_icons
```

L'identifiant `fr.pictureink.teleink` devient définitif dès le premier envoi
sur Google Play. Le script règle tout ce que Google demande :

- Android 16 (API 36) visé — obligatoire pour toute nouvelle appli — et
  compilation contre l'API 37, avec le plugin Android Gradle (9.2.1) et Gradle
  (9.4.1) relevés si `flutter create` en a mis de plus anciens ;
- HTTPS uniquement (le trafic en clair n'est plus autorisé) ;
- signature de publication dès que `android/key.properties` existe (étape 2).

## 2. Clé d'envoi (une fois)

Google signe lui-même l'appli distribuée (*Play App Signing*) ; toi, tu signes
ce que tu lui envoies avec une **clé d'envoi**. Perdue, elle se remplace par le
support de Google, mais c'est long : garde-la avec la clé du firmware.

```sh
# keytool est fourni avec Android Studio :
#   macOS : "/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/keytool"
keytool -genkey -v -keystore ~/teleink-upload.jks -keyalg RSA -keysize 2048 \
        -validity 10000 -alias upload
```

Puis créer `app/android/key.properties` (jamais publié : `flutter create` l'a
déjà mis dans `android/.gitignore`) :

```properties
storePassword=le mot de passe choisi
keyPassword=le mot de passe choisi
keyAlias=upload
storeFile=/Users/toi/teleink-upload.jks
```

Relancer `dart run tool/configure_platforms.dart` : il doit afficher
« signature de publication : android/key.properties trouvé ».

**Si la famille a déjà l'APK** téléchargé depuis le serveur (`app/teleink.apk`) :
il n'a pas la même signature que la version du Play Store. Chacun devra le
désinstaller avant d'installer celle du Play Store (les cadres et photos ne
sont pas perdus : ils sont sur le serveur ; il suffira de rouvrir un lien
d'invitation, ou de reconfigurer le cadre pour le propriétaire).

## 3. Construire

```sh
flutter build appbundle --release
```

Résultat : `build/app/outputs/bundle/release/app-release.aab`. Le numéro de
version vient de `pubspec.yaml` (`version: 1.3.0+7` → code de version 7) :
**augmente le nombre après le `+` à chaque envoi**, Google refuse deux fois le
même.

## 4. Compte Play Console

1. <https://play.google.com/console> → compte **personnel** → 25 $ →
   vérification d'identité (quelques jours) → vérification du téléphone avec
   l'appli Play Console.
2. **Statut de professionnel (« trader »)** : appli gratuite, sans revenus →
   *non professionnel*. Ton adresse n'est alors pas affichée ; la fiche montre
   ton nom, ton pays et l'adresse e-mail de contact.
3. Prévois une adresse e-mail de contact publique (elle s'affiche sur la fiche) ;
   une adresse dédiée évite d'exposer la tienne.

## 5. Créer l'appli

*Créer une application* : nom **TeleInk**, langue **Français (France)**,
**Application**, **Gratuite** (une appli gratuite ne peut plus devenir payante),
cocher les déclarations.

## 6. Test interne (la famille)

1. *Tester et publier* → *Tests* → **Tests internes** → onglet *Testeurs* :
   créer une liste « Famille » avec les adresses Gmail.
2. *Créer une release* : accepter la signature par Google Play, déposer
   `app-release.aab`, nom de version « 1.3.0 », notes de version (« Première
   version »), *Suivant* → *Enregistrer et publier*.
3. Onglet *Testeurs* → **Copier le lien** et l'envoyer à la famille. Chacun
   l'ouvre **avec le compte Google de sa liste**, accepte, puis touche
   « Télécharger sur Google Play ». Les mises à jour arrivent ensuite comme
   pour n'importe quelle appli.
4. Mettre ce même lien dans `server/config.php` → `'app_android_url'` : la page
   d'installation du serveur (QR code du cadre, invitations) le propose alors à
   la place de l'APK. Quelqu'un qui n'est pas dans la liste verra une erreur :
   ajoute-le d'abord à la liste.

La Play Console affiche, sur son tableau de bord, ce qu'il reste à remplir
avant de pouvoir publier : en général les sections 7 et 8 ci-dessous.

## 7. Contenu de l'appli (*Règles et programmes* → *Contenu de l'appli*)

**Règles de confidentialité** — produire la page avec ton nom et ton adresse
de contact (`python3 docs/store/confidentialite.py "Prénom Nom" contact@exemple.fr`,
depuis la racine du projet), la mettre en ligne en HTTPS, puis coller son adresse.
Où l'héberger : à la racine de tes pages perso
(`https://monsite.pages-perso.free.fr/confidentialite.html`, hors du
dossier du serveur), ou sur GitHub Pages si tu préfères ne pas montrer
l'adresse de tes pages perso. Le même texte est dans l'appli (Réglages →
Confidentialité), comme Google le demande.

**Annonces** : non.

**Accès à l'appli** : « Toutes les fonctionnalités sont disponibles sans accès
spécial » (pas de compte ni de mot de passe).

**Classification du contenu** (questionnaire IARC) — catégorie *Toutes les
autres applis* :

| Question | Réponse |
|---|---|
| Contenu pertinent (sexe, violence, langage) dans le package | Non |
| Interagir ou échanger du contenu (images) | **Oui** |
| Le contenu des utilisateurs est-il la source principale ? | **Oui** |
| Partage public de nudité / de violence | Non (rien n'est public) |
| Bloquer des utilisateurs ou du contenu | **Oui** (le propriétaire bloque un expéditeur) |
| Signaler des utilisateurs ou du contenu | **Oui** (« Signaler » sur chaque photo) |
| Modération des conversations | Non (pas de conversations) |
| Interactions limitées aux amis invités | **Oui** |
| Partage de la position avec d'autres utilisateurs, achats numériques | Non |

Ce que Google demande aux applis où les utilisateurs partagent du contenu,
et où c'est dans TeleInk :

- **conditions d'utilisation acceptées avant le premier envoi** : fenêtre au
  premier envoi, texte complet dans Réglages → Conditions d'utilisation ;
- **signaler** : « Signaler » sur chaque photo (raison + précision) ; le
  propriétaire voit un drapeau sur la photo, l'administrateur du serveur la
  retrouve sur `admin.php` (clé `admin_token` de `config.php`, e-mail
  facultatif avec `report_email`) et la retire ou classe le signalement ;
- **bloquer** : « Bloquer … » sur une photo, pour le propriétaire du cadre ;
  l'expéditeur perd l'accès au cadre, ses photos sont retirées ; déblocage
  dans les réglages du cadre.

Résultat attendu : tout public (PEGI 3), mention « Interactions entre
utilisateurs ».

**Public cible** : 18 ans et plus. « L'appli pourrait-elle attirer les
enfants ? » : non. (Choisir moins de 13 ans imposerait le programme Familles.)

**Sécurité des données** (« Autre contenu généré par l'utilisateur » couvre
aussi la précision d'un signalement) :

| Question | Réponse |
|---|---|
| L'appli collecte ou partage des données requises ? | Oui |
| Données chiffrées pendant le transfert ? | Oui (HTTPS uniquement) |
| Création de compte possible ? | Non |
| Moyen de demander la suppression des données ? | Oui (photos retirées dans l'appli, remise à zéro du cadre, e-mail de contact) |

| Type de données | Collectée | Partagée | Éphémère | Obligatoire ? | Finalité |
|---|---|---|---|---|---|
| Photos et vidéos → **Photos** | Oui | Non | Non | Obligatoire | Fonctionnalités de l'appli |
| Infos personnelles → **Nom** (prénom) | Oui | Non | Non | Facultative | Fonctionnalités de l'appli |
| Position → **Position approximative** | Oui | Non | Non | Facultative | Fonctionnalités de l'appli |
| Activité dans les applis → **Autre contenu généré par l'utilisateur** (petit mot) | Oui | Non | Non | Facultative | Fonctionnalités de l'appli |
| Activité dans les applis → **Historique des recherches dans l'appli** (lieu de la météo, envoyé à Open-Meteo) | Oui | Non | **Oui** | Facultative | Fonctionnalités de l'appli |
| Identifiants de l'appareil ou autres → **Identifiants de l'appareil ou autres** (identifiant aléatoire de l'appli) | Oui | Non | Non | Obligatoire | Fonctionnalités de l'appli |

« Partagée » veut dire transmise à un tiers : les photos montrées aux proches
invités (à la demande de l'utilisateur) et Open-Meteo (prestataire qui traite
une recherche) n'en sont pas, selon les définitions de Google.

**Identifiant publicitaire** : non utilisé. **Applis gouvernementales,
fonctionnalités financières, santé, actualités** : non.

## 8. Fiche du Play Store (*Croissance* → *Présence sur le Store* → *Fiche principale*)

**Nom** (30 caractères max) :

```
TeleInk – cadre photo e-ink
```

**Description courte** (80 max) :

```
Envoyez vos photos sur le cadre e-ink couleur de vos proches, depuis la galerie.
```

**Description complète** :

```
TeleInk relie votre téléphone à un cadre photo à encre électronique couleur installé chez un proche, idéal chez les grands-parents. Choisissez une photo dans votre galerie, touchez Partager puis TeleInk : elle s'affiche sur le cadre au rendez-vous du jour.

• Envoi direct depuis la galerie, une ou plusieurs photos à la fois
• Recadrage au doigt ; couleurs préparées automatiquement pour les six encres de l'écran
• Un petit mot avec la photo, émojis compris, affiché sous l'image avec votre prénom
• Photo du jour : une nouvelle photo chaque jour, dans l'ordre d'envoi
• Carrousel : le cadre fait défiler ses photos tout seul, même sans WiFi
• Bandeau facultatif : date du jour et météo
• Plusieurs cadres, plusieurs personnes : le propriétaire invite ses proches par un simple lien (WhatsApp, SMS, e-mail)
• Configuration d'un nouveau cadre en deux minutes, par Bluetooth

Matériel nécessaire
TeleInk fonctionne avec un cadre Seeed reTerminal E1004 (13,3 pouces, encre couleur Spectra 6) équipé du firmware TeleInk, relié à un serveur TeleInk. Sans cadre, l'appli n'a pas d'usage.

Entre proches seulement
Seules les personnes invitées sur un cadre voient ses photos. Le propriétaire peut retirer n'importe quelle photo et bloquer un expéditeur ; chacun peut signaler une photo.

Vie privée
Pas de compte, pas de publicité, pas de traceurs. Toutes les liaisons sont chiffrées. Le mot de passe WiFi va directement du téléphone au cadre, il ne passe jamais par Internet.

TeleInk est une appli indépendante, sans lien avec Seeed Studio.
```

**Éléments graphiques** : icône `icone-512.png`, image de présentation
`banniere-1024x500.png`, et **2 à 8 captures d'écran** prises sur ton téléphone
(en portrait), par exemple : l'accueil avec un cadre, le recadrage avec un petit
mot, la page d'un cadre avec ses photos, les réglages du bandeau. La photo de la
bannière vient de l'aperçu de rendu du projet : si ce n'est pas une de tes
photos, refais-la avec une des tiennes (`python3 docs/store/banniere.py ma_photo.jpg`).

**Catégorie** : Photographie. **Coordonnées** : l'adresse e-mail de contact.

## 9. Mises à jour

Augmenter `version:` dans `pubspec.yaml` (par ex. `1.3.1+8`), refaire
`flutter build appbundle --release`, puis *Tests internes* → *Créer une
release* → déposer le nouveau fichier.

## 10. Plus tard : publication publique

- Un compte personnel récent doit d'abord faire un **test fermé** avec au
  moins **12 testeurs inscrits sans interruption pendant 14 jours**, puis
  demander l'accès à la production. Le test interne ne compte pas : il faudra
  créer un test fermé, la famille pouvant faire ces 12 testeurs.
- L'examen de Google se fera sans cadre : prévoir un cadre de démonstration sur
  le serveur (un lien d'invitation pour les examinateurs) et le décrire dans
  *Accès à l'appli*.
- Comme l'appli n'a pas de serveur préréglé, les autres utilisateurs devront
  avoir le leur (voir la section du README sur la diffusion).
