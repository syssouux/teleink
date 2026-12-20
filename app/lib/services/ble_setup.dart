// Appairage Bluetooth d'un cadre neuf (voir firmware/main/ble_prov.c).

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

const kSvc = '7e1e0001-5c1a-4e6b-9f3d-2a7c4b8e9d10';
const kInfo = '7e1e0002-5c1a-4e6b-9f3d-2a7c4b8e9d10';
const kWifi = '7e1e0003-5c1a-4e6b-9f3d-2a7c4b8e9d10';
const kConfig = '7e1e0004-5c1a-4e6b-9f3d-2a7c4b8e9d10';
const kStatus = '7e1e0005-5c1a-4e6b-9f3d-2a7c4b8e9d10';

class BleSetupException implements Exception {
  BleSetupException(this.message);
  final String message;
  @override
  String toString() => message;
}

class FoundFrame {
  FoundFrame({required this.deviceId, required this.name, required this.rssi});
  final String deviceId;
  final String name;
  final int rssi;
}

class WifiNetwork {
  WifiNetwork(this.ssid, this.rssi, this.secured);
  final String ssid;
  final int rssi;
  final bool secured;
}

class DeviceInfo {
  DeviceInfo({required this.id, required this.model, required this.fw, required this.server});
  final String id;
  final String model;
  final String fw;
  final String server;
}

class SetupStatus {
  SetupStatus(this.state, this.message, this.id);
  final String state; // waiting, received, connecting, registering, ok, wifi_auth, wifi_notfound, wifi_fail, server_fail
  final String message;
  final String id;

  bool get done => state == 'ok';
  bool get failed => const {'wifi_auth', 'wifi_notfound', 'wifi_fail', 'server_fail', 'bad_json'}.contains(state);
}

class BleSetup {
  String? _deviceId;
  int _mtu = 23;

  /// Vérifie que le Bluetooth est utilisable (demande les autorisations si besoin).
  static Future<void> ensureReady() async {
    try {
      await UniversalBle.requestPermissions();
    } catch (_) {
      // certaines plateformes n'ont rien à demander
    }
    final state = await UniversalBle.getBluetoothAvailabilityState();
    switch (state) {
      case AvailabilityState.poweredOn:
        return;
      case AvailabilityState.poweredOff:
        throw BleSetupException('Activez le Bluetooth du téléphone puis réessayez.');
      case AvailabilityState.unauthorized:
        throw BleSetupException("Autorisez l'accès au Bluetooth pour TeleInk dans les réglages du téléphone.");
      case AvailabilityState.unsupported:
        throw BleSetupException('Ce téléphone ne prend pas en charge le Bluetooth basse consommation.');
      default:
        // état encore inconnu (iOS au démarrage) : on attend un peu
        await Future<void>.delayed(const Duration(milliseconds: 800));
        final again = await UniversalBle.getBluetoothAvailabilityState();
        if (again != AvailabilityState.poweredOn) {
          throw BleSetupException('Bluetooth indisponible. Vérifiez qu’il est activé.');
        }
    }
  }

  /// Recherche les cadres en mode appairage pendant [duration].
  static Stream<List<FoundFrame>> scan({Duration duration = const Duration(seconds: 12)}) {
    final found = <String, FoundFrame>{};
    late StreamController<List<FoundFrame>> controller;
    StreamSubscription<BleDevice>? sub;
    Timer? timer;

    Future<void> stop() async {
      timer?.cancel();
      await sub?.cancel();
      try {
        await UniversalBle.stopScan();
      } catch (_) {}
      if (!controller.isClosed) await controller.close();
    }

    controller = StreamController<List<FoundFrame>>(
      onListen: () async {
        sub = UniversalBle.scanStream.listen((d) {
          final name = d.name ?? d.rawName ?? '';
          if (!name.startsWith('TeleInk')) return;
          found[d.deviceId] = FoundFrame(deviceId: d.deviceId, name: name, rssi: d.rssi ?? -100);
          if (!controller.isClosed) {
            final list = found.values.toList()..sort((a, b) => b.rssi.compareTo(a.rssi));
            controller.add(list);
          }
        });
        try {
          await UniversalBle.startScan(
            scanFilter: ScanFilter(withNamePrefix: ['TeleInk']),
            // L'ESP32-S3 émet des annonces « classiques » (BLE 4.x) : sans `legacy`,
            // certains Android ne les remontent pas.
            platformConfig: PlatformConfig(
              android: AndroidOptions(legacy: true, scanMode: AndroidScanMode.lowLatency),
            ),
          );
        } catch (e) {
          if (!controller.isClosed) controller.addError(BleSetupException('Recherche Bluetooth impossible : $e'));
        }
        timer = Timer(duration, stop);
      },
      onCancel: stop,
    );
    return controller.stream;
  }

  Future<void> connect(String deviceId) async {
    _deviceId = deviceId;
    try {
      await UniversalBle.connect(deviceId, timeout: const Duration(seconds: 15));
      await UniversalBle.discoverServices(deviceId);
    } catch (_) {
      throw BleSetupException('Connexion au cadre impossible. Rapprochez-vous et réessayez.');
    }
    try {
      _mtu = await UniversalBle.requestMtu(deviceId, 247);
    } catch (_) {
      _mtu = 23;
    }
  }

  Future<void> disconnect() async {
    final id = _deviceId;
    if (id == null) return;
    try {
      await UniversalBle.disconnect(id);
    } catch (_) {}
  }

  Future<String> _readString(String char) async {
    final id = _deviceId;
    if (id == null) throw BleSetupException('Cadre non connecté');
    final bytes = await UniversalBle.read(id, kSvc, char, timeout: const Duration(seconds: 10));
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<DeviceInfo> readInfo() async {
    final j = jsonDecode(await _readString(kInfo));
    if (j is! Map) throw BleSetupException('Réponse inattendue du cadre');
    return DeviceInfo(
      id: '${j['id'] ?? ''}',
      model: '${j['model'] ?? ''}',
      fw: '${j['fw'] ?? ''}',
      server: '${j['server'] ?? ''}',
    );
  }

  Future<List<WifiNetwork>> readWifi() async {
    try {
      final j = jsonDecode(await _readString(kWifi));
      if (j is! List) return [];
      final list = <WifiNetwork>[];
      for (final e in j) {
        if (e is Map && e['s'] is String) {
          list.add(WifiNetwork(e['s'] as String, (e['r'] as num?)?.toInt() ?? -100, e['a'] == 1));
        }
      }
      list.sort((a, b) => b.rssi.compareTo(a.rssi));
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<SetupStatus> readStatus() async {
    final j = jsonDecode(await _readString(kStatus));
    if (j is! Map) return SetupStatus('waiting', '', '');
    return SetupStatus('${j['st'] ?? ''}', '${j['msg'] ?? ''}', '${j['id'] ?? ''}');
  }

  /// Envoie la configuration en morceaux : octet 0 = drapeaux (1 = premier, 2 = dernier).
  Future<void> sendConfig({
    required String owner,
    required String ssid,
    required String password,
    required String server,
    required String name,
  }) async {
    final id = _deviceId;
    if (id == null) throw BleSetupException('Cadre non connecté');
    // owner : clé de cette appli, qui devient propriétaire du cadre
    final payload = utf8.encode(
        jsonEncode({'ssid': ssid, 'pass': password, 'server': server, 'name': name, 'owner': owner}));
    final chunk = (_mtu - 4).clamp(19, 180);
    for (var off = 0; off < payload.length; off += chunk) {
      final end = (off + chunk < payload.length) ? off + chunk : payload.length;
      final flags = (off == 0 ? 1 : 0) | (end == payload.length ? 2 : 0);
      final data = Uint8List(end - off + 1);
      data[0] = flags;
      data.setRange(1, data.length, payload, off);
      await UniversalBle.write(id, kSvc, kConfig, data, timeout: const Duration(seconds: 10));
    }
  }
}
