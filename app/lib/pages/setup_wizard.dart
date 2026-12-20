import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models.dart';
import '../services/api.dart';
import '../services/app_state.dart';
import '../services/ble_setup.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'frame_page.dart';

enum _Step { scan, connecting, form, sending }

/// Configuration d'un cadre en Bluetooth, sans code : l'appli se connecte au
/// cadre le plus proche (il bipe pour confirmer), on choisit le WiFi, c'est fini.
/// Sert aussi à changer de WiFi : le cadre garde son code, ses réglages et ses photos.
class SetupWizardPage extends StatefulWidget {
  const SetupWizardPage({super.key, this.bleName});

  /// Nom Bluetooth à rejoindre directement (lien teleink://setup?ble=…).
  final String? bleName;

  @override
  State<SetupWizardPage> createState() => _SetupWizardPageState();
}

class _SetupWizardPageState extends State<SetupWizardPage> {
  /// Laisse le temps de voir les cadres alentour avant de choisir le plus proche.
  static const _settle = Duration(milliseconds: 2500);

  final _ble = BleSetup();
  _Step _step = _Step.scan;
  String? _error;

  StreamSubscription<List<FoundFrame>>? _scanSub;
  Timer? _autoPick;
  List<FoundFrame> _found = [];
  bool _scanning = false;
  bool _connected = false;

  DeviceInfo? _device;
  FrameInfo? _existing;
  List<WifiNetwork> _networks = [];
  String? _ssid; // null = saisie manuelle
  bool _obscure = true;
  String _progress = '';
  int _rotation = 0;

  final _manualSsid = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _server = TextEditingController();
  String _frameServer = ''; // adresse donnée par le cadre lui-même
  String? _wifiError;
  String? _serverError;
  bool _serverOpen = false; // options avancées ouvertes (serveur à saisir)

  @override
  void initState() {
    super.initState();
    _server.text = app.defaultServer;
    WidgetsBinding.instance.addPostFrameCallback((_) => _startScan());
  }

  @override
  void dispose() {
    _autoPick?.cancel();
    _scanSub?.cancel();
    if (_connected) _ble.disconnect();
    for (final c in [_manualSsid, _password, _name, _server]) {
      c.dispose();
    }
    super.dispose();
  }

  // --------------------------------------------------------------- recherche

  Future<void> _startScan() async {
    _autoPick?.cancel();
    _autoPick = null;
    setState(() {
      _error = null;
      _step = _Step.scan;
      _found = [];
      _scanning = true;
    });
    try {
      await BleSetup.ensureReady();
    } on BleSetupException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _scanning = false;
      });
      return;
    }
    await _scanSub?.cancel();
    _scanSub = BleSetup.scan().listen(
      (list) {
        if (!mounted || _step != _Step.scan) return;
        setState(() => _found = list);
        final wanted = widget.bleName;
        if (wanted != null) {
          for (final f in list) {
            if (f.name == wanted) {
              _connect(f);
              return;
            }
          }
        } else {
          _autoPick ??= Timer(_settle, _pickNearest);
        }
      },
      onError: (Object e) {
        if (mounted) setState(() => _error = '$e');
      },
      onDone: () {
        if (!mounted) return;
        setState(() => _scanning = false);
        if (_step == _Step.scan && _found.isNotEmpty) _pickNearest();
      },
    );
  }

  /// Un seul cadre en vue, ou un cadre nettement plus proche que les autres :
  /// on s'y connecte sans rien demander. Sinon on laisse choisir.
  void _pickNearest() {
    if (!mounted || _step != _Step.scan || _found.isEmpty) return;
    final sorted = [..._found]..sort((a, b) => b.rssi.compareTo(a.rssi));
    final clearlyNearest = sorted.length == 1 || sorted[0].rssi - sorted[1].rssi >= 12;
    if (clearlyNearest) _connect(sorted.first);
  }

  Future<void> _connect(FoundFrame f) async {
    if (_step == _Step.connecting) return; // déjà en cours (résultats de scan en rafale)
    _autoPick?.cancel();
    setState(() {
      _step = _Step.connecting;
      _scanning = false;
      _error = null;
    });
    await _scanSub?.cancel();
    _scanSub = null;
    try {
      await _ble.connect(f.deviceId);
      _connected = true;
      final info = await _ble.readInfo();
      final nets = await _ble.readWifi();
      // Serveur : celui du cadre s'il en connaît un (version « famille » du firmware,
      // ou cadre déjà configuré), sinon celui de l'appli ; vide = à saisir.
      final server = app.frame(info.id)?.server ??
          (info.server.isNotEmpty ? TeleInkApi.normalizeServer(info.server) : app.defaultServer);
      _frameServer = info.server.isNotEmpty ? TeleInkApi.normalizeServer(info.server) : '';
      FrameInfo? existing;
      if (server.isNotEmpty) {
        try {
          existing = await TeleInkApi.getFrame(server, info.id);
        } catch (_) {
          existing = null; // cadre neuf : inconnu du serveur
        }
      }
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _device = info;
        _existing = existing;
        _networks = nets;
        _ssid = nets.isNotEmpty ? nets.first.ssid : null;
        _server.text = server;
        _serverOpen = server.isEmpty;
        _name.text = existing?.settings.name ?? (app.senderName.isEmpty ? '' : 'Cadre de ${app.senderName}');
        _rotation = existing?.settings.rotation ?? 0;
        _step = _Step.form;
      });
    } catch (e) {
      await _ble.disconnect();
      _connected = false;
      if (!mounted) return;
      setState(() {
        _error = e is BleSetupException ? e.message : 'Connexion au cadre impossible : $e';
        _step = _Step.scan;
      });
    }
  }

  // ----------------------------------------------------------------- envoi

  String get _chosenSsid => (_ssid ?? _manualSsid.text).trim();

  Future<void> _submit() async {
    setState(() => _wifiError = _chosenSsid.isEmpty ? 'Choisissez le WiFi de la maison' : null);
    if (_wifiError != null) return;

    var server = TeleInkApi.normalizeServer(_server.text);
    setState(() {
      _serverError = server.isEmpty ? 'Indiquez l’adresse de votre serveur TeleInk' : null;
      _serverOpen |= _serverError != null;
    });
    if (_serverError != null) return;
    final name = _name.text.trim().isEmpty ? 'Mon cadre' : _name.text.trim();
    setState(() {
      _step = _Step.sending;
      _progress = 'Envoi de la configuration…';
      _error = null;
    });
    if (server != _frameServer) {
      // Adresse saisie ou venue de l'appli : on vérifie d'abord qu'un serveur TeleInk y répond
      setState(() => _progress = 'Vérification du serveur…');
      final found = await TeleInkApi.findServer(server);
      if (!mounted) return;
      if (found == null) {
        setState(() {
          _step = _Step.form;
          _serverError = 'Aucun serveur TeleInk à cette adresse';
          _serverOpen = true;
        });
        return;
      }
      server = found;
      setState(() => _progress = 'Envoi de la configuration…');
    }

    try {
      await _ble.sendConfig(
          owner: app.appKey, ssid: _chosenSsid, password: _password.text, server: server, name: name);
    } catch (e) {
      _fail('Envoi impossible : $e');
      return;
    }

    // Le cadre répond via la caractéristique « statut » : on l'interroge régulièrement.
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    var readErrors = 0;
    SetupStatus? st;
    while (mounted && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      SetupStatus? cur;
      try {
        cur = await _ble.readStatus();
      } catch (_) {
        cur = null;
      }
      if (cur == null) {
        if (++readErrors >= 6) break;
        continue;
      }
      readErrors = 0;
      st = cur;
      if (cur.done || cur.failed) break;
      final msg = switch (cur.state) {
        'connecting' => 'Le cadre se connecte au WiFi…',
        'registering' => 'Le cadre s’enregistre sur le serveur…',
        _ => 'Le cadre traite la configuration…',
      };
      if (msg != _progress) setState(() => _progress = msg);
    }
    if (!mounted) return;

    final status = st;
    if (status == null || (!status.done && !status.failed)) {
      _fail('Le cadre ne répond plus. Rapprochez-vous, puis réessayez.');
      return;
    }
    if (status.failed) {
      setState(() {
        _step = _Step.form;
        switch (status.state) {
          case 'wifi_auth':
            _wifiError = 'Mot de passe WiFi refusé';
          case 'wifi_notfound':
            _wifiError = 'Réseau introuvable. Le cadre n’utilise que le WiFi 2,4 GHz.';
          case 'wifi_fail':
            _wifiError = 'Connexion au WiFi impossible. Rapprochez le cadre de la box.';
          case 'server_fail':
            _error = '${status.message.isNotEmpty ? status.message : 'Serveur injoignable'}. '
                'Vérifiez l’adresse du serveur (options avancées).';
            _serverOpen = true;
          case 'no_server':
            _serverError = 'Indiquez l’adresse de votre serveur TeleInk';
            _serverOpen = true;
          default:
            _error = status.message.isNotEmpty ? status.message : 'Configuration refusée';
        }
      });
      return;
    }

    // Succès : le cadre est enregistré, on l'ajoute à l'appli.
    setState(() => _progress = 'Cadre connecté ! Ajout à l’appli…');
    await _ble.disconnect();
    _connected = false;
    final id = status.id.isNotEmpty ? status.id : (_device?.id ?? '');
    FrameInfo? info;
    for (var attempt = 0; attempt < 4 && info == null; attempt++) {
      try {
        info = await app.addFrame(id, server);
      } on ApiException {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }
    }
    if (info == null) {
      _fail('Le cadre est connecté mais le serveur ne le trouve pas encore. '
          'Réessayez dans un instant depuis « J’ai reçu une invitation », code ${formatFrameId(id)}.');
      return;
    }
    final changes = <String, dynamic>{};
    if (info.settings.name != name) changes['name'] = name;
    if (info.settings.rotation != _rotation) changes['rotation'] = _rotation;
    if (_existing == null) changes['timezone'] = guessTimezone();
    if (changes.isNotEmpty) {
      try {
        app.storeInfo(await TeleInkApi.updateSettings(server, id, changes));
      } on ApiException {
        // pas grave : modifiable dans les réglages du cadre
      }
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    showMessage(context, _existing == null ? 'Cadre prêt ! Partagez-le à vos proches.' : 'WiFi mis à jour');
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => FramePage(frameId: id)));
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _step = _connected ? _Step.form : _Step.scan;
    });
  }

  // ------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_existing != null ? 'Reconnecter le cadre' : 'Configurer un cadre')),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: KeyedSubtree(key: ValueKey(_step), child: _body()),
        ),
      ),
    );
  }

  Widget _body() {
    switch (_step) {
      case _Step.scan:
        return _scanView();
      case _Step.connecting:
        return _waiting('Connexion au cadre…');
      case _Step.form:
        return _form();
      case _Step.sending:
        return _waiting(_progress);
    }
  }

  Widget _errorBox() {
    if (_error == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Icon(Icons.error_outline_rounded, color: scheme.onErrorContainer),
        const SizedBox(width: 10),
        Expanded(child: Text(_error!, style: TextStyle(color: scheme.onErrorContainer))),
      ]),
    );
  }

  Widget _scanView() {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final sorted = [..._found]..sort((a, b) => b.rssi.compareTo(a.rssi));
    return ListView(padding: const EdgeInsets.all(24), children: [
      _errorBox(),
      const SizedBox(height: 8),
      Center(
        child: SizedBox(
          width: 96,
          height: 96,
          child: Stack(alignment: Alignment.center, children: [
            if (_scanning) const SizedBox.expand(child: CircularProgressIndicator(strokeWidth: 3)),
            Icon(Icons.bluetooth_searching_rounded, size: 48, color: scheme.primary),
          ]),
        ),
      ),
      const SizedBox(height: 20),
      Text(
        _scanning ? 'Recherche du cadre…' : (sorted.isEmpty ? 'Aucun cadre trouvé' : 'Quel cadre configurer ?'),
        style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 10),
      Text(
        'Restez à côté du cadre. Il doit afficher « Bonjour ! » ou « WiFi introuvable ».\n'
        'Sinon, maintenez un de ses boutons 5 secondes jusqu’au double bip.',
        style: t.bodyMedium,
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 24),
      for (final (i, f) in sorted.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Card(
            child: ListTile(
              leading: const CircleAvatar(child: Icon(Icons.photo_size_select_actual_outlined)),
              title: Text(i == 0 ? 'Le cadre le plus proche' : 'Autre cadre',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${f.name} · ${f.rssi > -65 ? 'tout près' : (f.rssi > -80 ? 'à proximité' : 'plus loin')}'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _connect(f),
            ),
          ),
        ),
      if (!_scanning)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: OutlinedButton.icon(
            onPressed: _startScan,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Chercher à nouveau'),
          ),
        ),
    ]);
  }

  Widget _waiting(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(width: 56, height: 56, child: CircularProgressIndicator(strokeWidth: 5)),
          const SizedBox(height: 24),
          Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          const SpectraBar(),
        ]),
      ),
    );
  }

  Widget _form() {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 40), children: [
      _errorBox(),
      Card(
        child: ListTile(
          leading: const Icon(Icons.check_circle_rounded, color: Colors.green),
          title: Text(_existing != null ? '« ${_existing!.settings.name} » trouvé' : 'Cadre trouvé'),
          subtitle: Text(_existing != null
              ? 'Il vient de biper. Ses photos et réglages sont conservés.'
              : 'Il vient de biper pour confirmer.'),
        ),
      ),
      const SectionTitle('WiFi de la maison'),
      if (_networks.isNotEmpty)
        Card(
          child: Column(children: [
            for (final n in _networks.take(8))
              ListTile(
                leading: Icon(_ssid == n.ssid ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    color: _ssid == n.ssid ? scheme.primary : null),
                title: Text(n.ssid),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (n.secured) const Icon(Icons.lock_outline_rounded, size: 18),
                  const SizedBox(width: 6),
                  Icon(n.rssi > -60
                      ? Icons.signal_wifi_4_bar_rounded
                      : (n.rssi > -75 ? Icons.network_wifi_3_bar_rounded : Icons.network_wifi_1_bar_rounded)),
                ]),
                onTap: () => setState(() => _ssid = n.ssid),
              ),
            ListTile(
              leading: Icon(_ssid == null ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                  color: _ssid == null ? scheme.primary : null),
              title: const Text('Autre réseau…'),
              onTap: () => setState(() => _ssid = null),
            ),
          ]),
        ),
      if (_ssid == null) ...[
        const SizedBox(height: 10),
        TextField(
          controller: _manualSsid,
          decoration: const InputDecoration(labelText: 'Nom du réseau WiFi'),
        ),
      ],
      if (_wifiError != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_wifiError!, style: TextStyle(color: scheme.error)),
        ),
      const SizedBox(height: 12),
      TextField(
        controller: _password,
        obscureText: _obscure,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: 'Mot de passe du WiFi',
          suffixIcon: IconButton(
            icon: Icon(_obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
      ),
      const SizedBox(height: 6),
      Text('Le cadre fonctionne en WiFi 2,4 GHz (la plupart des box le proposent).', style: t.bodySmall),
      const SectionTitle('Nom du cadre'),
      TextField(
        controller: _name,
        maxLength: 40,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'ex. Chez Papi et Mamie'),
      ),
      const SectionTitle('Sens du cadre'),
      OrientationPicker(value: _rotation, showFlip: false, onChanged: (r) => setState(() => _rotation = r)),
      Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          // Ouvert d'office quand il faut saisir le serveur (version publique du firmware)
          key: ValueKey(_serverOpen),
          initiallyExpanded: _serverOpen,
          tilePadding: EdgeInsets.zero,
          title: const Text('Options avancées'),
          children: [
            TextField(
              controller: _server,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Adresse du serveur TeleInk',
                hintText: 'ex. https://exemple.fr/teleink',
                helperText: _frameServer.isNotEmpty && _server.text == _frameServer
                    ? 'Donnée par le cadre'
                    : null,
                errorText: _serverError,
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: _submit,
        icon: const Icon(Icons.wifi_rounded),
        label: const Text('Connecter le cadre'),
      ),
    ]);
  }
}
