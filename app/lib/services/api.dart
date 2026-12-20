import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.code = 'error', this.status = 0});

  final String message;
  final String code;
  final int status;

  @override
  String toString() => message;
}

class UploadResult {
  UploadResult({required this.imageId, required this.queuePosition, required this.frame});

  final String imageId;
  final int? queuePosition;
  final FrameInfo frame;
}

/// Client de l'API PHP (server/api.php).
class TeleInkApi {
  static final http.Client _client = http.Client();

  /// Clé de cette installation de l'appli (32 hex) : le serveur reconnaît ainsi
  /// le propriétaire d'un cadre et l'auteur de chaque photo.
  static String appKey = '';

  static Map<String, String> get _headers => {if (appKey.isNotEmpty) 'X-TeleInk-App': appKey};
  static const _timeout = Duration(seconds: 30);
  static const _uploadTimeout = Duration(seconds: 120);

  /// Demande au cadre de formater sa carte SD (propriétaire) à sa prochaine connexion.
  static Future<FrameInfo> formatSd(String server, String id) async =>
      _frame(server, await _post(_uri(server, 'screen_update', {'screen': id}), const {'sd_format': true}));

  /// Normalise une adresse saisie à la main ("monsite.fr/teleink/" -> "https://monsite.fr/teleink").
  /// L'appli ne parle qu'en HTTPS : « http:// » devient « https:// », et les
  /// anciennes adresses Free (<login>.free.fr, en clair seulement) deviennent
  /// https://<login>.pages-perso.free.fr : même page, en HTTPS.
  static String normalizeServer(String input) {
    var s = input.trim();
    if (s.isEmpty) return s;
    if (s.toLowerCase().startsWith('http://')) {
      s = 'https://${s.substring(7)}';
    } else if (!s.toLowerCase().startsWith('https://')) {
      s = 'https://$s';
    }
    if (s.endsWith('/api.php')) s = s.substring(0, s.length - '/api.php'.length);
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return upgradeFreeUrl(s);
  }

  static final _freeLegacy = RegExp(r'^https?://([a-z0-9-]{1,63})\.free\.fr(?=[/?#]|$)', caseSensitive: false);
  static const _freeNotPages = {
    'www', 'ftpperso', 'assistance', 'portail', 'subscribe', 'adsl', 'mail', 'imp', 'pages-perso'
  };

  /// http://<login>.free.fr/… -> https://<login>.pages-perso.free.fr/… (sinon inchangée).
  static String upgradeFreeUrl(String url) {
    final m = _freeLegacy.firstMatch(url);
    if (m == null) return url;
    final login = m.group(1)!.toLowerCase();
    if (_freeNotPages.contains(login)) return url;
    return 'https://$login.pages-perso.free.fr${url.substring(m.end)}';
  }

  static Uri _uri(String server, String action, [Map<String, String> query = const {}]) {
    final base = Uri.parse('${normalizeServer(server)}/api.php');
    // La clé d'appli part aussi dans l'URL : certains hébergeurs filtrent les en-têtes.
    return base.replace(queryParameters: {'a': action, ...query, if (appKey.isNotEmpty) 'app': appKey});
  }

  static Map<String, dynamic> _decode(http.Response r) {
    Map<String, dynamic>? body;
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      if (d is Map<String, dynamic>) body = d;
    } catch (_) {
      body = null;
    }
    if (body == null) {
      throw ApiException('Réponse inattendue du serveur (HTTP ${r.statusCode}). Vérifiez son adresse.',
          status: r.statusCode);
    }
    if (body['ok'] != true) {
      throw ApiException(body['error'] is String ? body['error'] as String : 'Erreur du serveur',
          code: body['code'] is String ? body['code'] as String : 'error', status: r.statusCode);
    }
    return body;
  }

  static Future<Map<String, dynamic>> _get(Uri uri) async {
    try {
      final r = await _client.get(uri, headers: _headers).timeout(_timeout);
      return _decode(r);
    } on TimeoutException {
      throw ApiException('Le serveur ne répond pas.', code: 'timeout');
    } on http.ClientException catch (e) {
      throw ApiException('Connexion impossible : ${e.message}', code: 'network');
    }
  }

  static Future<Map<String, dynamic>> _post(Uri uri, Map<String, dynamic> body) async {
    try {
      final r = await _client
          .post(uri, headers: {..._headers, 'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(_timeout);
      return _decode(r);
    } on TimeoutException {
      throw ApiException('Le serveur ne répond pas.', code: 'timeout');
    } on http.ClientException catch (e) {
      throw ApiException('Connexion impossible : ${e.message}', code: 'network');
    }
  }

  static FrameInfo _frame(String server, Map<String, dynamic> body) =>
      FrameInfo.fromJson(normalizeServer(server), Map<String, dynamic>.from(body['screen'] as Map));

  /// Vérifie qu'une adresse héberge bien un serveur TeleInk.
  static Future<bool> ping(String server) async {
    try {
      final b = await _get(_uri(server, 'ping'));
      return b['service'] == 'teleink';
    } catch (_) {
      return false;
    }
  }

  /// Vérifie une adresse saisie à la main (toujours en HTTPS) ; null si aucun
  /// serveur TeleInk n'y répond.
  static Future<String?> findServer(String input) async {
    final s = normalizeServer(input);
    if (s.isEmpty) return null;
    return await ping(s) ? s : null;
  }

  static Future<FrameInfo> getFrame(String server, String id) async =>
      _frame(server, await _get(_uri(server, 'screen', {'screen': id})));

  static Future<FrameInfo> updateSettings(String server, String id, Map<String, dynamic> changes) async =>
      _frame(server, await _post(_uri(server, 'screen_update', {'screen': id}), changes));

  static Future<FrameInfo> deleteImage(String server, String id, String imageId) async =>
      _frame(server, await _post(_uri(server, 'image_delete', {'screen': id, 'img': imageId}), const {}));

  /// Signale une photo (raisons : inappropriate, privacy, other) au propriétaire
  /// du cadre et à l'administrateur du serveur.
  static Future<FrameInfo> reportImage(String server, String id, String imageId,
          {required String reason, String note = ''}) async =>
      _frame(server,
          await _post(_uri(server, 'image_report', {'screen': id, 'img': imageId}), {'reason': reason, 'note': note}));

  /// Propriétaire : bloque l'expéditeur d'une photo (ses photos sont retirées).
  /// « Afficher sur le cadre » (cancel : annule la demande).
  static Future<FrameInfo> showImage(String server, String id, String imageId, {bool cancel = false}) async =>
      _frame(server,
          await _post(_uri(server, 'image_show', {'screen': id, 'img': imageId}), cancel ? const {'cancel': true} : const {}));

  /// Nouveau message d'une photo déjà envoyée ('' : sans message).
  static Future<FrameInfo> setCaption(String server, String id, String imageId, String caption) async =>
      _frame(server, await _post(_uri(server, 'image_caption', {'screen': id, 'img': imageId}), {'caption': caption}));

  static Future<FrameInfo> blockSender(String server, String id, String imageId) async =>
      _frame(server, await _post(_uri(server, 'sender_block', {'screen': id, 'img': imageId}), const {}));

  static Future<FrameInfo> unblockSender(String server, String id, String blockedId) async =>
      _frame(server, await _post(_uri(server, 'sender_unblock', {'screen': id}), {'id': blockedId}));

  /// Envoie une photo préparée par le téléphone : [portrait] et [landscape] sont
  /// les images du panneau compressées (le serveur donne à chaque cadre celle de
  /// son orientation), [thumb] la vignette JPEG, [caption] le message affiché
  /// dans le bandeau du cadre. [toCarousel] : directement dans le carrousel
  /// (propriétaire uniquement), sinon dans la pile.
  static Future<UploadResult> upload({
    required String server,
    required String frameId,
    required Uint8List portrait,
    required Uint8List landscape,
    required Uint8List thumb,
    String sender = '',
    String caption = '',
    bool toCarousel = false,
  }) async {
    final req = http.MultipartRequest('POST', _uri(server, 'upload', {'screen': frameId}))
      ..headers.addAll(_headers)
      ..fields['sender'] = sender
      ..fields['caption'] = caption
      ..fields['dest'] = toCarousel ? 'carousel' : 'queue'
      ..files.add(http.MultipartFile.fromBytes('p', portrait, filename: 'p.z'))
      ..files.add(http.MultipartFile.fromBytes('l', landscape, filename: 'l.z'))
      ..files.add(http.MultipartFile.fromBytes('thumb', thumb, filename: 'thumb.jpg'));
    try {
      final streamed = await _client.send(req).timeout(_uploadTimeout);
      final r = await http.Response.fromStream(streamed);
      final body = _decode(r);
      return UploadResult(
        imageId: body['image'] as String? ?? '',
        queuePosition: (body['queue_position'] as num?)?.toInt(),
        frame: _frame(server, body),
      );
    } on TimeoutException {
      throw ApiException("L'envoi a pris trop de temps.", code: 'timeout');
    } on http.ClientException catch (e) {
      throw ApiException('Envoi impossible : ${e.message}', code: 'network');
    }
  }
}
