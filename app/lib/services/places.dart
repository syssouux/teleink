// Recherche d'un lieu pour la météo du cadre (géocodage Open-Meteo, sans clé)
// et position du téléphone (GPS). Seules les coordonnées sont ensuite envoyées
// au serveur TeleInk ; le cadre interroge lui-même Open-Meteo chaque jour.

import 'dart:async';
import 'dart:convert';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

class Place {
  Place({required this.name, required this.detail, required this.lat, required this.lon});

  final String name; // "Rognac"
  final String detail; // "Bouches-du-Rhône, France"
  final double lat;
  final double lon;
}

class PlaceException implements Exception {
  PlaceException(this.message);
  final String message;
  @override
  String toString() => message;
}

class Places {
  static final http.Client _client = http.Client();

  /// Villes correspondant à [query] (en français), les plus peuplées d'abord.
  static Future<List<Place>> search(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search', {
      'name': q,
      'count': '8',
      'language': 'fr',
      'format': 'json',
    });
    try {
      final r = await _client.get(uri).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) throw PlaceException('Recherche indisponible (HTTP ${r.statusCode}).');
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      final list = j is Map ? j['results'] : null;
      if (list is! List) return const [];
      return [
        for (final e in list)
          if (e is Map && e['latitude'] is num && e['longitude'] is num)
            Place(
              name: '${e['name'] ?? ''}',
              detail: [e['admin2'], e['admin1'], e['country']]
                  .whereType<String>()
                  .where((s) => s.isNotEmpty)
                  .toSet()
                  .join(', '),
              lat: (e['latitude'] as num).toDouble(),
              lon: (e['longitude'] as num).toDouble(),
            ),
      ];
    } on TimeoutException {
      throw PlaceException('La recherche a pris trop de temps.');
    } on http.ClientException catch (e) {
      throw PlaceException('Recherche impossible : ${e.message}');
    }
  }

  /// Position actuelle du téléphone (précision réduite : suffisante pour la météo).
  static Future<Place> here() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw PlaceException('Activez la localisation du téléphone puis réessayez.');
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      throw PlaceException('Autorisez la localisation pour TeleInk dans les réglages du téléphone.');
    }
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 20)),
      );
      // Arrondie au centième de degré (≈ 1 km) : assez pour la météo, rien de plus
      // ne quitte le téléphone.
      double r(double v) => (v * 100).roundToDouble() / 100;
      return Place(name: 'Position du téléphone', detail: '', lat: r(p.latitude), lon: r(p.longitude));
    } on TimeoutException {
      throw PlaceException('Position introuvable pour l’instant. Réessayez près d’une fenêtre.');
    }
  }
}
