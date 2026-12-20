// Tests unitaires : flutter test
// (fichier nommé widget_test.dart pour que `flutter create .` ne le remplace pas)

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:teleink/imaging/pipeline.dart';
import 'package:teleink/models.dart';
import 'package:teleink/util/format.dart';

// Petit panneau de test : 60 x 80 en natif (portrait)
const _nw = 60;
const _nh = 80;

Uint8List _inflate(Uint8List z) => Uint8List.fromList(ZLibDecoder(raw: true).convert(z));

Set<int> _codes(Uint8List packed) => {
      for (final b in packed) ...[b >> 4, b & 0x0F],
    };

PreparedPhoto _run(Uint8List rgba, int w, int h, [CropRect crop = CropRect.full]) =>
    preparePhotoSync(SourcePixels(rgba, w, h), crop, nativeWidth: _nw, nativeHeight: _nh);

Uint8List _solid(int w, int h, int r, int g, int b) {
  final px = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    px[i * 4] = r;
    px[i * 4 + 1] = g;
    px[i * 4 + 2] = b;
    px[i * 4 + 3] = 255;
  }
  return px;
}

void main() {
  test('codes de cadre et libellés', () {
    expect(normalizeFrameId('7kq2m-xh9wd'), '7KQ2MXH9WD');
    expect(normalizeFrameId('7KQ2M XH9WO'), '7KQ2MXH9W0');
    expect(isValidFrameId('7KQ2MXH9WD'), isTrue);
    expect(isValidFrameId('7KQ2MXH9W'), isFalse);
    expect(isValidFrameId('7KQ2MXH9WU'), isFalse); // U exclu (base32 Crockford)
    expect(formatFrameId('7KQ2MXH9WD'), '7KQ2M-XH9WD');
    expect(everyFr(1440), 'chaque jour');
    expect(everyFr(360), 'toutes les 6 heures');
    expect(everyFr(4320), 'tous les 3 jours');
    expect(carouselEveryOptions.keys.every((m) => m >= 360), isTrue);
    expect(sizeFr(812), '812 Mo');
    expect(sizeFr(30436), '30 Go');
  });

  test('réglages du bandeau et mémoire du cadre', () {
    final s = FrameSettings.fromJson({'name': 'Salon', 'weather': true, 'weather_lat': 43.4871, 'weather_lon': 5.231});
    expect(s.showCaption, isTrue); // par défaut
    expect(s.showDate, isFalse);
    expect(s.hasWeatherPlace, isTrue);
    expect(s.bandFor(withCaption: false), isTrue);
    final quiet = FrameSettings.fromJson({'show_caption': true});
    expect(quiet.bandFor(withCaption: false), isFalse);
    expect(quiet.bandFor(withCaption: true), isTrue);
    expect(quiet.toJson()['weather_lat'], isNull);
    final st = FrameStatus.fromJson({
      'storage': {'medium': 'sd', 'sd': 'ok', 'count': 812, 'total_mb': 30436, 'used_mb': 240},
      'sd_format_pending': false,
    });
    expect(st.storage.onSd, isTrue);
    expect(st.storage.count, 812);
    expect(FrameStatus.fromJson(const {}).storage.onSd, isFalse);
  });

  test('deux variantes compressées, 2 pixels par octet', () {
    final res = _run(_solid(60, 80, 200, 40, 30), 60, 80);
    expect(_inflate(res.portrait).length, _nw * _nh ~/ 2);
    expect(_inflate(res.landscape).length, _nw * _nh ~/ 2);
    expect(res.thumbWidth, 60);
    expect(res.thumbHeight, 80);
    expect(res.thumb.length, 60 * 80 * 4);
  });

  test('un gris neutre n’utilise que le noir et le blanc', () {
    for (final v in [60, 128, 200]) {
      final res = _run(_solid(60, 80, v, v, v), 60, 80);
      expect(_codes(_inflate(res.portrait)).difference({0x0, 0x1}), isEmpty, reason: 'gris $v (portrait)');
      expect(_codes(_inflate(res.landscape)).difference({0x0, 0x1}), isEmpty, reason: 'gris $v (paysage)');
    }
  });

  test('un rouge franc utilise l’encre rouge', () {
    final res = _run(_solid(60, 80, 220, 20, 10), 60, 80);
    expect(_codes(_inflate(res.portrait)), contains(0x3));
  });

  test('même format que l’écran : la photo remplit tout', () {
    final res = _run(_solid(60, 80, 220, 20, 10), 60, 80);
    final p = _inflate(res.portrait);
    // première ligne : pas de bande blanche
    expect(_codes(Uint8List.sublistView(p, 0, _nw ~/ 2)), contains(0x3));
  });

  test('format très différent : bandes blanches', () {
    // photo panoramique (4:1) sur un écran portrait : centrée, bandes en haut et en bas
    final res = _run(_solid(200, 50, 220, 20, 10), 200, 50);
    final p = _inflate(res.portrait);
    final firstRow = Uint8List.sublistView(p, 0, _nw ~/ 2);
    final middleRow = Uint8List.sublistView(p, (_nh ~/ 2) * (_nw ~/ 2), (_nh ~/ 2 + 1) * (_nw ~/ 2));
    expect(_codes(firstRow), {0x1});
    expect(_codes(middleRow), contains(0x3));
  });

  test('le recadrage ne garde que la zone choisie', () {
    // moitié gauche rouge, moitié droite bleue ; on garde la moitié gauche
    const w = 120, h = 80;
    final px = _solid(w, h, 220, 20, 10);
    for (var y = 0; y < h; y++) {
      for (var x = w ~/ 2; x < w; x++) {
        final i = (y * w + x) * 4;
        px[i] = 10;
        px[i + 1] = 40;
        px[i + 2] = 200;
      }
    }
    final res = _run(px, w, h, const CropRect(0, 0, 0.5, 1));
    final codes = _codes(_inflate(res.portrait));
    expect(codes, contains(0x3));
    expect(codes, isNot(contains(0x5)));
    expect(res.thumbWidth, 60);
  });

  test('rotation 90° : même convention que le firmware', () {
    // Vue paysage 4 x 2 (cadre tourné à droite), natif 2 x 4.
    // Seul le pixel logique (0,0) est jaune (indice 2).
    final idx = Uint8List(4 * 2)..[0] = 2;
    final out = packNative(idx, 4, 2, 2, 4, 90);
    // logique (lx,ly) = (0,0) -> natif (nx = ly, ny = nh-1-lx) = (0,3)
    expect(out[3 * 1] >> 4, 0x2);
    expect(out.where((b) => b != 0).length, 1);
  });

  test('rotation 270° : coin opposé', () {
    final idx = Uint8List(4 * 2)..[0] = 2;
    final out = packNative(idx, 4, 2, 2, 4, 270);
    // logique (0,0) -> natif (nx = nw-1-ly, ny = lx) = (1,0)
    expect(out[0] & 0x0F, 0x2);
  });
}
