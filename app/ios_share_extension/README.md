# Extension de partage iOS (« Partager » → TeleInk)

Sur Android, le partage depuis la galerie fonctionne dès que
`tool/configure_platforms.dart` a été lancé. Sur iOS, Apple impose une
**extension de partage** : une petite cible Xcode en plus de l'appli.
C'est une opération manuelle d'environ 10 minutes, à faire une seule fois.

Pré-requis : un Mac avec Xcode 16 ou plus, un compte développeur Apple
(le compte gratuit suffit pour tester sur votre iPhone, mais les *App Groups*
demandent un compte payant pour être signés sur un vrai appareil).

## 0. Swift Package Manager

`receive_sharing_intent` n'existe qu'en paquet Swift :

```sh
flutter config --enable-swift-package-manager
cd app && flutter pub get && flutter build ios --config-only
```

## 1. Créer la cible

1. Ouvrir `ios/Runner.xcworkspace` dans Xcode.
2. **File → New → Target… → Share Extension**, nom : `Share Extension`
   (langage Swift). Refuser « Activate scheme » si Xcode le propose.
3. Cible `Share Extension` → **General** → *Minimum Deployments* : la même
   version d'iOS que la cible `Runner`.

## 2. Remplacer les fichiers générés

Copier les deux fichiers de ce dossier dans `ios/Share Extension/` en
écrasant ceux créés par Xcode :

- `ShareViewController.swift`
- `Info.plist`

(garder `Base.lproj/MainInterface.storyboard` tel quel).

## 3. Donner accès au plugin

Cible `Share Extension` → **General** → *Frameworks and Libraries* → **+** →
choisir **FlutterGeneratedPluginSwiftPackage**.

## 4. Groupe d'applis commun

1. Cible `Runner` → **Signing & Capabilities** → **+ Capability → App Groups**,
   ajouter le groupe affiché par `dart run tool/configure_platforms.dart`
   (par défaut `group.fr.pictureink.teleink`).
2. Même chose pour la cible `Share Extension`, **même groupe**.
3. Cible `Share Extension` → **Build Settings** → **+ → Add User-Defined Setting** :
   `CUSTOM_GROUP_ID` = ce même groupe. (Pour `Runner`, le script l'a déjà ajouté
   dans `ios/Flutter/Debug.xcconfig` et `Release.xcconfig`.)

L'identifiant de l'extension doit être celui de l'appli suivi d'un suffixe,
par exemple `fr.pictureink.teleink.ShareExtension` (c'est ce que fait Xcode).

## 5. Ordre de compilation

Cible `Runner` → **Build Phases** : faire glisser **Embed Foundation Extensions**
au-dessus de **Thin Binary**. Sans cela : erreur « Cycle inside Runner ».

## 6. Tester

```sh
flutter run --release
```

Dans Photos : sélectionner une ou plusieurs photos → Partager → TeleInk.
L'appli s'ouvre sur l'écran d'envoi avec vos cadres habituels déjà cochés.

En cas d'erreur « No such module 'receive_sharing_intent' » : refaire l'étape 3
puis l'étape 5, et `Product → Clean Build Folder`.
