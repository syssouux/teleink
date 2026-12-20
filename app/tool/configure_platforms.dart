// Complète les projets Android et iOS générés par `flutter create` :
// autorisations Bluetooth/photos/position, réception des partages, liens teleink://,
// HTTPS uniquement, et pour Google Play : Android 16 (API 36) visé et signature de
// publication lue dans android/key.properties (voir docs/store/GOOGLE_PLAY.md).
//
// Usage (depuis le dossier app/) :
//   flutter create --org fr.pictureink --project-name teleink --platforms=android,ios .
//   dart run tool/configure_platforms.dart
//
// Le script est idempotent : on peut le relancer sans risque.

import 'dart:io';

void main() {
  var ok = true;
  ok &= _android();
  ok &= _androidGradle();
  ok &= _androidToolchain();
  ok &= _ios();
  stdout.writeln(ok
      ? '\nTerminé. Pour iOS, suivez encore ios_share_extension/README.md (extension de partage).'
      : '\nCertaines étapes ont échoué : voir les messages ci-dessus.');
  exit(ok ? 0 : 1);
}

String _insertBefore(String s, String anchor, String text, {bool last = false}) {
  final i = last ? s.lastIndexOf(anchor) : s.indexOf(anchor);
  if (i < 0) throw StateError('repère introuvable : $anchor');
  return s.substring(0, i) + text + s.substring(i);
}

bool _android() {
  final f = File('android/app/src/main/AndroidManifest.xml');
  if (!f.existsSync()) {
    stderr.writeln('Android : ${f.path} absent (lancez d’abord flutter create).');
    return false;
  }
  var s = f.readAsStringSync();

  if (!s.contains('android.permission.BLUETOOTH_SCAN')) {
    final m = RegExp(r'<manifest[^>]*>').firstMatch(s)!;
    s = s.replaceRange(m.end, m.end, '''

    <!-- TeleInk : réseau + appairage Bluetooth du cadre -->
    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN"
        android:usesPermissionFlags="neverForLocation" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30" />
    <uses-feature android:name="android.hardware.bluetooth_le" android:required="false" />
''');
  }
  if (!s.contains('android.permission.ACCESS_COARSE_LOCATION')) {
    final m = RegExp(r'<manifest[^>]*>').firstMatch(s)!;
    s = s.replaceRange(m.end, m.end, '''

    <!-- TeleInk : position approximative, pour la météo du cadre (facultatif) -->
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
''');
  }

  s = s.replaceFirst(RegExp(r'android:label="[^"]*"'), 'android:label="TeleInk"');
  // HTTPS uniquement (les stores le demandent, et l'appli ne parle qu'en HTTPS) :
  // on retire l'autorisation du trafic en clair qu'ajoutaient les anciennes versions.
  s = s.replaceAll(RegExp(r'\s*android:usesCleartextTraffic="true"'), '');
  s = s.replaceAll('android:launchMode="singleTop"', 'android:launchMode="singleTask"');

  if (!s.contains('android.intent.action.SEND_MULTIPLE')) {
    s = _insertBefore(s, '</activity>', '''
            <!-- Partager des photos depuis la galerie vers TeleInk -->
            <intent-filter>
                <action android:name="android.intent.action.SEND" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:mimeType="image/*" />
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.SEND_MULTIPLE" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:mimeType="image/*" />
            </intent-filter>
            <!-- Liens teleink://join?... (invitation) et teleink://setup?... (QR du cadre) -->
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="teleink" />
            </intent-filter>
            <!-- Les liens sont gérés par app_links, pas par le routeur Flutter -->
            <meta-data android:name="flutter_deeplinking_enabled" android:value="false" />
        ''');
  }
  f.writeAsStringSync(s);
  stdout.writeln('Android : AndroidManifest.xml configuré.');
  return true;
}

/// android/app/build.gradle.kts : Android 16 (API 36) au moins, et signature de
/// publication si android/key.properties existe (sinon clé de débogage, comme avant).
bool _androidGradle() {
  final f = File('android/app/build.gradle.kts');
  if (!f.existsSync()) {
    stderr.writeln('Android : ${f.path} absent (lancez d’abord flutter create avec Flutter 3.38 ou plus).');
    return false;
  }
  var s = f.readAsStringSync();
  // Compilation contre Android 17 (API 37), exigée par receive_sharing_intent
  // (la version visée reste 36, ci-dessous).
  s = s.replaceFirst(
      RegExp(r'compileSdk\s*=\s*(?:maxOf\(flutter\.compileSdkVersion,\s*\d+\)|flutter\.compileSdkVersion\b)[ \t]*(?://[^\n]*)?'),
      'compileSdk = maxOf(flutter.compileSdkVersion, 37) // API 37 : exigée par receive_sharing_intent');
  s = s.replaceFirst(RegExp(r'targetSdk\s*=\s*flutter\.targetSdkVersion\b'),
      'targetSdk = maxOf(flutter.targetSdkVersion, 36) // Google Play : API 36 au moins');

  if (!s.contains('keystorePropertiesFile')) {
    s = 'import java.io.FileInputStream\nimport java.util.Properties\n\n$s';
    s = _insertBefore(s, '\nandroid {', '''

// TeleInk : signature de publication (Google Play), lue dans android/key.properties.
// Sans ce fichier, la version « release » est signée avec la clé de débogage.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}
''');
    s = _insertBefore(s, '    buildTypes {', '''    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

''');
    final before = s;
    s = s.replaceFirst('signingConfig = signingConfigs.getByName("debug")',
        'signingConfig = signingConfigs.getByName(if (keystorePropertiesFile.exists()) "release" else "debug")');
    if (s == before) {
      stderr.writeln('Android : signingConfig de la version release introuvable dans ${f.path} : '
          'à régler à la main (voir docs/store/GOOGLE_PLAY.md).');
      f.writeAsStringSync(s);
      return false;
    }
  }
  if (!s.contains('maxOf(flutter.targetSdkVersion, 36)') && !RegExp(r'targetSdk\s*=\s*3[6-9]').hasMatch(s)) {
    stderr.writeln('Android : targetSdk introuvable dans ${f.path} : mettez targetSdk = 36 à la main.');
  }
  f.writeAsStringSync(s);
  final key = File('android/key.properties').existsSync();
  stdout.writeln('Android : build.gradle.kts configuré (API 36, signature '
      '${key ? 'de publication : android/key.properties trouvé' : 'de débogage : android/key.properties absent'}).');
  return true;
}

/// Compiler contre l'API 37 demande le plugin Android Gradle 9.2 ou plus, qui
/// lui-même demande Gradle 9.4.1 ou plus : on relève les versions trop anciennes
/// laissées par flutter create (jamais on ne les baisse).
bool _androidToolchain() {
  var ok = true;
  final settings = File('android/settings.gradle.kts');
  if (settings.existsSync()) {
    final s = settings.readAsStringSync();
    final m = RegExp(r'(id\("com\.android\.application"\)\s+version\s+")(\d+)\.(\d+)\.(\d+)(")').firstMatch(s);
    if (m == null) {
      stderr.writeln('Android : version du plugin Android Gradle introuvable dans ${settings.path} '
          '(il faut la 9.2.1 ou plus).');
      ok = false;
    } else if (_older([int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!)], const [9, 2, 1])) {
      settings.writeAsStringSync(s.replaceRange(m.start, m.end, '${m[1]}9.2.1${m[5]}'));
      stdout.writeln('Android : plugin Android Gradle ${m[2]}.${m[3]}.${m[4]} → 9.2.1 (nécessaire pour l’API 37).');
    }
  } else {
    stderr.writeln('Android : ${settings.path} absent.');
    ok = false;
  }
  final wrapper = File('android/gradle/wrapper/gradle-wrapper.properties');
  if (wrapper.existsSync()) {
    final s = wrapper.readAsStringSync();
    final m = RegExp(r'gradle-(\d+)\.(\d+)(?:\.(\d+))?-(all|bin)\.zip').firstMatch(s);
    if (m == null) {
      stderr.writeln('Android : version de Gradle introuvable dans ${wrapper.path} (il faut la 9.4.1 ou plus).');
      ok = false;
    } else if (_older([int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3] ?? '0')], const [9, 4, 1])) {
      if (s.contains('distributionSha256Sum')) {
        stderr.writeln('Android : ${wrapper.path} fixe une somme de contrôle : passez Gradle en 9.4.1 à la main.');
        ok = false;
      } else {
        wrapper.writeAsStringSync(s.replaceRange(m.start, m.end, 'gradle-9.4.1-${m[4]}.zip'));
        stdout.writeln('Android : Gradle ${m[1]}.${m[2]}${m[3] != null ? '.${m[3]}' : ''} → 9.4.1.');
      }
    }
  }
  return ok;
}

bool _older(List<int> a, List<int> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}

bool _ios() {
  final f = File('ios/Runner/Info.plist');
  if (!f.existsSync()) {
    stderr.writeln('iOS : ${f.path} absent (lancez d’abord flutter create).');
    return false;
  }
  var s = f.readAsStringSync();

  s = s.replaceFirstMapped(
    RegExp(r'(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)'),
    (m) => '${m[1]}TeleInk${m[2]}',
  );

  final add = StringBuffer();
  void key(String k, String xml) {
    if (!s.contains('<key>$k</key>')) add.write('\t<key>$k</key>\n$xml\n');
  }

  key('NSBluetoothAlwaysUsageDescription',
      '\t<string>Le Bluetooth sert à configurer le WiFi de votre cadre photo TeleInk.</string>');
  key('NSPhotoLibraryUsageDescription', '\t<string>Choisissez les photos à envoyer sur votre cadre.</string>');
  key('NSLocationWhenInUseUsageDescription',
      '\t<string>Votre position sert seulement à choisir la météo affichée sur le cadre.</string>');
  key('FlutterDeepLinkingEnabled', '\t<false/>');
  // HTTPS uniquement : on retire l'exception ajoutée par les anciennes versions
  s = s.replaceFirst(
      RegExp(r'\s*<key>NSAppTransportSecurity</key>\s*<dict>\s*<key>NSAllowsArbitraryLoads</key>\s*<true/>\s*</dict>'),
      '');
  // Chiffrement standard seulement (HTTPS) : pas de déclaration d'exportation à fournir
  key('ITSAppUsesNonExemptEncryption', '\t<false/>');
  key('AppGroupId', '\t<string>\$(CUSTOM_GROUP_ID)</string>');
  key('CFBundleURLTypes', '''
\t<array>
\t\t<dict>
\t\t\t<key>CFBundleTypeRole</key>
\t\t\t<string>Editor</string>
\t\t\t<key>CFBundleURLName</key>
\t\t\t<string>fr.pictureink.teleink</string>
\t\t\t<key>CFBundleURLSchemes</key>
\t\t\t<array>
\t\t\t\t<string>teleink</string>
\t\t\t\t<string>ShareMedia-\$(PRODUCT_BUNDLE_IDENTIFIER)</string>
\t\t\t</array>
\t\t</dict>
\t</array>''');

  if (add.isNotEmpty) s = _insertBefore(s, '</dict>', add.toString(), last: true);
  f.writeAsStringSync(s);
  stdout.writeln('iOS : Info.plist configuré.');

  // Groupe d'applis partagé avec l'extension de partage (receive_sharing_intent) :
  // CUSTOM_GROUP_ID = group.<identifiant de l'appli>, à reporter dans l'extension.
  final group = 'group.${_bundleId() ?? 'fr.pictureink.teleink'}';
  for (final name in ['Debug', 'Release']) {
    final x = File('ios/Flutter/$name.xcconfig');
    if (x.existsSync()) {
      final c = x.readAsStringSync();
      if (!c.contains('CUSTOM_GROUP_ID')) {
        x.writeAsStringSync('${c.trimRight()}\nCUSTOM_GROUP_ID=$group\n');
      }
    }
  }
  stdout.writeln('iOS : CUSTOM_GROUP_ID=$group (à reprendre pour l’extension de partage).');
  return true;
}

/// Identifiant de l'appli iOS (PRODUCT_BUNDLE_IDENTIFIER de la cible Runner).
String? _bundleId() {
  final f = File('ios/Runner.xcodeproj/project.pbxproj');
  if (!f.existsSync()) return null;
  for (final m in RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = "?([A-Za-z0-9.\-]+)"?;').allMatches(f.readAsStringSync())) {
    final id = m[1]!;
    if (!id.endsWith('RunnerTests') && !id.contains('Share')) return id;
  }
  return null;
}
