import 'package:flutter_test/flutter_test.dart';
import 'package:teleink/services/api.dart';

void main() {
  test('les anciennes adresses Free passent en HTTPS', () {
    expect(TeleInkApi.normalizeServer('http://monsite.free.fr/teleink/'),
        'https://monsite.pages-perso.free.fr/teleink');
    expect(TeleInkApi.normalizeServer('monsite.free.fr/teleink'),
        'https://monsite.pages-perso.free.fr/teleink');
    expect(TeleInkApi.normalizeServer('https://MonSite.Free.fr'), 'https://monsite.pages-perso.free.fr');
    expect(TeleInkApi.normalizeServer('https://monsite.pages-perso.free.fr/teleink'),
        'https://monsite.pages-perso.free.fr/teleink');
    expect(TeleInkApi.normalizeServer('https://www.free.fr/x'), 'https://www.free.fr/x');
    expect(TeleInkApi.normalizeServer('https://x.free.fr:8080/t'), 'https://x.free.fr:8080/t');
  });

  test('HTTPS uniquement', () {
    expect(TeleInkApi.normalizeServer('http://exemple.fr/teleink/'), 'https://exemple.fr/teleink');
    expect(TeleInkApi.normalizeServer('HTTP://exemple.fr'), 'https://exemple.fr');
    expect(TeleInkApi.normalizeServer('exemple.fr/teleink/api.php'), 'https://exemple.fr/teleink');
  });
}
