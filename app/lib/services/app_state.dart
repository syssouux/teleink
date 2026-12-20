import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import 'api.dart';

/// Aucun serveur n'est préréglé dans l'appli diffusée : elle apprend l'adresse
/// du cadre pendant la configuration Bluetooth (version « famille » du firmware)
/// ou d'un lien d'invitation, sinon on la saisit (réglages de l'appli).
const kDefaultServer = '';

/// État global de l'appli : cadres enregistrés sur ce téléphone et préférences.
class AppState extends ChangeNotifier {
  final List<FrameRef> frames = [];
  final Map<String, FrameInfo> _info = {};
  final Map<String, String> _errors = {};
  final Set<String> _gone = {};

  String senderName = '';
  String defaultServer = kDefaultServer;

  /// Clé propre à cette installation (voir TeleInkApi.appKey).
  String appKey = '';
  Set<String> lastSelection = {};
  bool loaded = false;

  SharedPreferences? _prefs;

  FrameInfo? info(String id) => _info[id];
  String? error(String id) => _errors[id];

  /// Le serveur ne connaît plus ce cadre : il a été remis à zéro (bouton 10 s) ou supprimé.
  bool gone(String id) => _gone.contains(id);

  /// Le propriétaire de ce cadre a retiré l'accès à ce téléphone.
  final Set<String> _blocked = {};
  bool blockedFrom(String id) => _blocked.contains(id);

  /// Version des conditions d'utilisation acceptées (0 = pas encore).
  int termsAccepted = 0;
  static const termsVersion = 1;
  bool get needsTerms => termsAccepted < termsVersion;

  Future<void> acceptTerms() async {
    termsAccepted = termsVersion;
    final p = _prefs ?? await SharedPreferences.getInstance();
    await p.setInt('terms_v', termsAccepted);
    notifyListeners();
  }

  FrameRef? frame(String id) {
    for (final f in frames) {
      if (f.id == id) return f;
    }
    return null;
  }

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final p = _prefs!;
    senderName = p.getString('sender_name') ?? '';
    defaultServer = TeleInkApi.normalizeServer(p.getString('default_server') ?? kDefaultServer);
    appKey = p.getString('app_key') ?? '';
    termsAccepted = p.getInt('terms_v') ?? 0;
    if (!RegExp(r'^[0-9a-f]{32}$').hasMatch(appKey)) {
      final rnd = Random.secure();
      appKey = List.generate(16, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await p.setString('app_key', appKey);
    }
    TeleInkApi.appKey = appKey;
    lastSelection = (p.getStringList('last_selection') ?? const []).toSet();
    frames.clear();
    final raw = p.getString('frames');
    if (raw != null) {
      try {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final e in list) {
            if (e is Map) {
              final ref = FrameRef.fromJson(Map<String, dynamic>.from(e));
              // Anciennes adresses Free en clair : passées en HTTPS une fois pour toutes
              frames.add(FrameRef(id: ref.id, server: TeleInkApi.normalizeServer(ref.server), name: ref.name));
            }
          }
        }
      } catch (_) {
        // préférences corrompues : on repart d'une liste vide
      }
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    final p = _prefs ?? await SharedPreferences.getInstance();
    await p.setString('frames', jsonEncode(frames.map((f) => f.toJson()).toList()));
    await p.setString('sender_name', senderName);
    await p.setString('default_server', defaultServer);
    await p.setStringList('last_selection', lastSelection.toList());
  }

  Future<void> setPreferences({String? sender, String? server}) async {
    if (sender != null) senderName = sender.trim();
    if (server != null) defaultServer = TeleInkApi.normalizeServer(server);
    await _save();
    notifyListeners();
  }

  Future<void> rememberSelection(Iterable<String> ids) async {
    lastSelection = ids.toSet();
    await _save();
  }

  /// Ajoute (ou met à jour) un cadre après avoir vérifié qu'il existe sur le serveur.
  Future<FrameInfo> addFrame(String id, String server) async {
    final info = await TeleInkApi.getFrame(server, id);
    final existing = frame(info.id);
    if (existing == null) {
      frames.add(FrameRef(id: info.id, server: TeleInkApi.normalizeServer(server), name: info.settings.name));
    } else {
      existing.name = info.settings.name;
    }
    _info[info.id] = info;
    _errors.remove(info.id);
    _gone.remove(info.id);
    // Premier cadre (invitation ou configuration) : son serveur devient celui de l'appli
    if (defaultServer.isEmpty) defaultServer = TeleInkApi.normalizeServer(server);
    await _save();
    notifyListeners();
    return info;
  }

  Future<void> removeFrame(String id) async {
    frames.removeWhere((f) => f.id == id);
    _info.remove(id);
    lastSelection.remove(id);
    await _save();
    notifyListeners();
  }

  void storeInfo(FrameInfo info) {
    _info[info.id] = info;
    _errors.remove(info.id);
    _gone.remove(info.id);
    _blocked.remove(info.id);
    final ref = frame(info.id);
    if (ref != null && ref.name != info.settings.name) {
      ref.name = info.settings.name;
      unawaited(_save());
    }
    notifyListeners();
  }

  Future<FrameInfo?> refresh(String id) async {
    final ref = frame(id);
    if (ref == null) return null;
    try {
      final info = await TeleInkApi.getFrame(ref.server, id);
      storeInfo(info);
      return info;
    } on ApiException catch (e) {
      _errors[id] = e.message;
      if (e.code == 'unknown_screen') {
        _gone.add(id);
        _info.remove(id);
      } else if (e.code == 'blocked') {
        _blocked.add(id);
        _info.remove(id);
      }
      notifyListeners();
      return null;
    }
  }

  Future<void> refreshAll() async {
    await Future.wait(frames.map((f) => refresh(f.id)));
  }
}

final app = AppState();
