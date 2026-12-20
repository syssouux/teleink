import 'dart:async';

import 'package:flutter/material.dart';

import '../models.dart';
import '../services/api.dart';
import '../services/app_state.dart';
import '../services/places.dart';
import '../util/format.dart';
import '../widgets/common.dart';

/// Réglages d'un cadre : réservés au propriétaire (le téléphone qui l'a installé).
class FrameSettingsPage extends StatefulWidget {
  const FrameSettingsPage({super.key, required this.frameId});

  final String frameId;

  @override
  State<FrameSettingsPage> createState() => _FrameSettingsPageState();
}

class _FrameSettingsPageState extends State<FrameSettingsPage> {
  late FrameSettings _orig;
  late FrameSettings _s;
  late final TextEditingController _name;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final info = app.info(widget.frameId);
    _orig = info?.settings.copy() ??
        FrameSettings.fromJson(const {'name': 'Mon cadre'});
    _s = _orig.copy();
    _name = TextEditingController(text: _s.name);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _changes {
    _s.name = _name.text.trim().isEmpty ? _orig.name : _name.text.trim();
    final a = _orig.toJson();
    final b = _s.toJson();
    return {
      for (final k in b.keys)
        if (a[k] != b[k]) k: b[k],
    };
  }

  bool get _dirty => _changes.isNotEmpty;

  Future<void> _save() async {
    final ref = app.frame(widget.frameId);
    final changes = _changes;
    if (ref == null || changes.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _saving = true);
    try {
      final updated = await TeleInkApi.updateSettings(ref.server, widget.frameId, changes);
      app.storeInfo(updated);
      if (!mounted) return;
      showMessage(context, 'Réglages enregistrés : le cadre les applique à son prochain rendez-vous '
          '(ou tout de suite par un appui sur son bouton « rafraîchir »).');
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickTime() async {
    final parts = _s.refreshTime.split(':');
    final initial = TimeOfDay(
      hour: int.tryParse(parts.first) ?? 7,
      minute: parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0,
    );
    final t = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: 'Heure du rendez-vous quotidien',
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (t != null) {
      setState(() => _s.refreshTime = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
    }
  }

  /// Choix du lieu de la météo (recherche ou position du téléphone).
  Future<bool> _pickPlace() async {
    final place = await showModalBottomSheet<Place>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _PlacePicker(),
    );
    if (place == null || !mounted) return false;
    setState(() {
      _s.weatherLat = double.parse(place.lat.toStringAsFixed(4));
      _s.weatherLon = double.parse(place.lon.toStringAsFixed(4));
      _s.weatherPlace = place.name.length > 60 ? place.name.substring(0, 60) : place.name;
      _s.weather = true;
    });
    return true;
  }

  Future<void> _unblock(FrameInfo info, BlockedSender b) async {
    try {
      app.storeInfo(await TeleInkApi.unblockSender(info.server, info.id, b.id));
      if (mounted) {
        setState(() {});
        showMessage(context, '${b.name.isEmpty ? 'Cet expéditeur' : b.name} peut de nouveau envoyer des photos');
      }
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    }
  }

  Future<void> _formatSd(FrameInfo info) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Formater la carte SD ?'),
        content: const Text(
          'Tout ce qu’elle contient sera effacé. Le cadre la préparera à son prochain rendez-vous '
          '(ou tout de suite par un appui sur son bouton « rafraîchir »), puis y rangera les photos du carrousel.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Formater')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      app.storeInfo(await TeleInkApi.formatSd(info.server, info.id));
      if (mounted) setState(() {});
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    }
  }

  Widget _storageCard(FrameInfo info, TextTheme t) {
    final st = info.status.storage;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ListTile(
          leading: Icon(st.onSd ? Icons.sd_card_rounded : Icons.memory_rounded),
          title: Text(st.onSd ? 'Carte microSD' : 'Mémoire interne du cadre'),
          subtitle: Text(st.totalMb > 0
              ? '${st.count} photo${st.count > 1 ? 's' : ''} · ${sizeFr(st.usedMb)} utilisés sur ${sizeFr(st.totalMb)}'
              : 'Le cadre l’indiquera à sa prochaine connexion.'),
        ),
        if (st.sdUnreadable && !info.status.sdFormatPending) ...[
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Une carte SD est insérée mais le cadre ne peut pas la lire (elle doit être en FAT32).',
                  style: t.bodyMedium?.copyWith(color: scheme.error)),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                onPressed: () => _formatSd(info),
                icon: const Icon(Icons.cleaning_services_rounded),
                label: const Text('Formater la carte SD'),
              ),
            ]),
          ),
        ],
        if (info.status.sdFormatPending)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text('Formatage de la carte SD prévu au prochain rendez-vous du cadre.', style: t.bodySmall),
          ),
        if (!st.onSd && !st.sdUnreadable)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              'Une carte microSD insérée dans le cadre prend le relais : le carrousel peut alors garder '
              'jusqu’à 1 000 photos (au lieu de ${info.carouselMax}).',
              style: t.bodySmall,
            ),
          ),
      ]),
    );
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Retirer ce cadre de l’appli ?'),
        content: const Text(
          'Le cadre continue de fonctionner et garde ses photos. '
          'Vous pourrez le rajouter avec un lien d’invitation.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Retirer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await app.removeFrame(widget.frameId);
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  void _showWifiHelp() {
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Changer de WiFi'),
        content: const Text(
          'Quand le cadre ne trouve plus son WiFi, une petite icône WiFi barrée apparaît '
          'dans un coin ; il continue d’afficher ses photos.\n\n'
          'Pour lui donner un nouveau WiFi : gardez son bouton appuyé 5 secondes, '
          'jusqu’au double bip, puis relâchez. Dans l’appli : « Ajouter un cadre » → '
          '« Configurer un cadre ». Il garde ses réglages et ses photos.\n\n'
          'Repartir de zéro (cadre donné ou revendu) : gardez le bouton appuyé 10 secondes, '
          'jusqu’aux trois bips. Photos, réglages, invités et WiFi sont effacés.',
        ),
        actions: [FilledButton(onPressed: () => Navigator.of(d).pop(), child: const Text('Compris'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = app.info(widget.frameId);
    final t = Theme.of(context).textTheme;
    final tzItems = Map<String, String>.from(timezones);
    if (!tzItems.containsKey(_s.timezone)) tzItems[_s.timezone] = _s.timezone;

    return PopScope(
      canPop: !_dirty || _saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: const Text('Modifications non enregistrées'),
            actions: [
              TextButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Abandonner')),
              FilledButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Rester')),
            ],
          ),
        );
        if (leave == true && context.mounted) {
          _s = _orig.copy();
          _name.text = _orig.name;
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Réglages du cadre'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Enregistrer', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 48), children: [
          TextField(
            controller: _name,
            maxLength: 40,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nom du cadre', hintText: 'ex. Chez Papi et Mamie'),
            onChanged: (_) => setState(() {}),
          ),

          const SectionTitle('Sens du cadre'),
          Text(
            'Les photos s’adaptent toutes seules au sens choisi (avec des bandes blanches '
            'si une photo n’a pas le même format).',
            style: t.bodySmall,
          ),
          const SizedBox(height: 12),
          OrientationPicker(value: _s.rotation, onChanged: (r) => setState(() => _s.rotation = r)),

          const SectionTitle('Photo du jour'),
          Card(
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.schedule_rounded),
                title: const Text('Chaque jour à'),
                subtitle: const Text('Le cadre se connecte une fois par jour : il affiche la nouvelle photo '
                    's’il y en a une et récupère les réglages.'),
                isThreeLine: true,
                trailing: Text(_s.refreshTime, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                onTap: _pickTime,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.public_rounded),
                title: const Text('Fuseau horaire du cadre'),
                subtitle: DropdownButton<String>(
                  value: _s.timezone,
                  isExpanded: true,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final e in tzItems.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() => _s.timezone = v ?? _s.timezone),
                ),
              ),
            ]),
          ),

          const SectionTitle('Carrousel'),
          Card(
            child: Column(children: [
              SwitchListTile(
                secondary: const Icon(Icons.view_carousel_rounded),
                title: const Text('Faire défiler les photos'),
                subtitle: Text('Le cadre garde jusqu’à ${info?.carouselMax ?? 80} photos et les fait défiler '
                    'lui-même, sans WiFi.'),
                value: _s.carousel,
                onChanged: (v) => setState(() => _s.carousel = v),
              ),
              if (_s.carousel) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: DropdownButtonFormField<int>(
                    initialValue: carouselEveryOptions.containsKey(_s.carouselEvery) ? _s.carouselEvery : 1440,
                    decoration: const InputDecoration(labelText: 'Changer de photo'),
                    items: [
                      for (final e in carouselEveryOptions.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => setState(() => _s.carouselEvery = v ?? 1440),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                          value: 'sequential',
                          label: Text('Dans l’ordre'),
                          icon: Icon(Icons.format_list_numbered_rounded)),
                      ButtonSegment(value: 'random', label: Text('Au hasard'), icon: Icon(Icons.shuffle_rounded)),
                    ],
                    selected: {_s.carouselOrder},
                    onSelectionChanged: (v) => setState(() => _s.carouselOrder = v.first),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    'Une photo du jour reste affichée jusqu’au rendez-vous suivant, puis rejoint le carrousel. '
                    'Changer souvent de photo consomme davantage de batterie.',
                    style: t.bodySmall,
                  ),
                ),
              ],
            ]),
          ),

          const SectionTitle('Bandeau en bas de l’écran'),
          Text(
            'Une bande blanche discrète sous la photo, seulement si l’une de ces options est active.',
            style: t.bodySmall,
          ),
          const SizedBox(height: 8),
          Card(
            child: Column(children: [
              SwitchListTile(
                secondary: const Icon(Icons.chat_bubble_outline_rounded),
                title: const Text('Messages des photos'),
                subtitle: const Text('Le petit mot écrit à l’envoi, avec le prénom de l’expéditeur.'),
                value: _s.showCaption,
                onChanged: (v) => setState(() => _s.showCaption = v),
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.event_rounded),
                title: const Text('Date du jour'),
                subtitle: const Text('« Jeudi 29 octobre », mise à jour chaque jour.'),
                value: _s.showDate,
                onChanged: (v) => setState(() => _s.showDate = v),
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.wb_sunny_outlined),
                title: const Text('Météo du jour'),
                subtitle: Text(_s.hasWeatherPlace
                    ? '${_s.weatherPlace.isEmpty ? 'Lieu choisi' : _s.weatherPlace} · températures mini / maxi'
                    : 'Choisissez le lieu (ville ou position du téléphone).'),
                value: _s.weather,
                onChanged: (v) async {
                  if (v && !_s.hasWeatherPlace && !await _pickPlace()) return;
                  setState(() => _s.weather = v);
                },
              ),
              if (_s.weather)
                ListTile(
                  leading: const SizedBox(width: 24),
                  title: const Text('Changer de lieu'),
                  trailing: const Icon(Icons.edit_location_alt_outlined),
                  onTap: _pickPlace,
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(
              'Pas d’heure : chaque mise à jour de l’écran couleur dure une vingtaine de secondes et le cadre '
              'dort entre deux photos, une horloge viderait la batterie en quelques semaines. '
              'Prévisions : Open-Meteo.com.',
              style: t.bodySmall,
            ),
          ),

          if (info != null) ...[
            const SectionTitle('Mémoire des photos'),
            _storageCard(info, t),
          ],

          if (info != null && info.blocked.isNotEmpty) ...[
            const SectionTitle('Expéditeurs bloqués'),
            Card(
              child: Column(children: [
                for (final b in info.blocked)
                  ListTile(
                    leading: const Icon(Icons.block_rounded),
                    title: Text(b.name.isEmpty ? 'Sans prénom' : b.name),
                    subtitle: Text('Bloqué le ${dateFr(b.time)}'),
                    trailing: TextButton(onPressed: () => _unblock(info, b), child: const Text('Débloquer')),
                  ),
              ]),
            ),
          ],

          const SectionTitle('Batterie'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('Afficher l’icône de batterie sur le cadre'),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'low', label: Text('Si faible')),
                    ButtonSegment(value: 'always', label: Text('Toujours')),
                    ButtonSegment(value: 'never', label: Text('Jamais')),
                  ],
                  selected: {_s.batteryIcon},
                  onSelectionChanged: (v) => setState(() => _s.batteryIcon = v.first),
                ),
                const SizedBox(height: 8),
                Text('L’éclair de charge s’affiche toujours quand le cadre est branché.', style: t.bodySmall),
              ]),
            ),
          ),

          const SectionTitle('Système'),
          Card(
            child: Column(children: [
              SwitchListTile(
                secondary: const Icon(Icons.system_update_rounded),
                title: const Text('Mises à jour automatiques'),
                subtitle: const Text('Installe les nouvelles versions du logiciel du cadre.'),
                value: _s.ota,
                onChanged: (v) => setState(() => _s.ota = v),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.wifi_rounded),
                title: const Text('Changer de WiFi'),
                trailing: const Icon(Icons.help_outline_rounded),
                onTap: _showWifiHelp,
              ),
              if (info != null) ...[
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.info_outline_rounded),
                  title: Text('Modèle ${info.model}'),
                  subtitle: Text([
                    if (info.fw.isNotEmpty) 'logiciel ${info.fw}',
                    if (info.status.batteryMv != null) '${(info.status.batteryMv! / 1000).toStringAsFixed(2)} V',
                    if (info.status.nextWakeAt > 0) 'prochain réveil ${whenFr(info.status.nextWakeAt)}',
                  ].join(' · ')),
                ),
              ],
            ]),
          ),

          const SizedBox(height: 24),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: _remove,
            icon: const Icon(Icons.link_off_rounded),
            label: const Text('Retirer ce cadre de l’appli'),
          ),
        ]),
      ),
    );
  }
}

/// Recherche d'une ville (Open-Meteo) ou position du téléphone.
class _PlacePicker extends StatefulWidget {
  const _PlacePicker();

  @override
  State<_PlacePicker> createState() => _PlacePickerState();
}

class _PlacePickerState extends State<_PlacePicker> {
  final _query = TextEditingController();
  Timer? _debounce;
  List<Place> _results = const [];
  bool _busy = false;
  String? _error;
  int _gen = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onChanged(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(q));
  }

  Future<void> _search(String q) async {
    final gen = ++_gen;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await Places.search(q);
      if (!mounted || gen != _gen) return;
      setState(() {
        _results = r;
        _busy = false;
        if (r.isEmpty && q.trim().length >= 2) _error = 'Aucun lieu trouvé.';
      });
    } on PlaceException catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    }
  }

  Future<void> _here() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final p = await Places.here();
      if (mounted) Navigator.of(context).pop(p);
    } on PlaceException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Position indisponible : $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text('Météo de quel lieu ?', style: t.titleLarge),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TextField(
              controller: _query,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Ville, ex. Rognac',
              ),
              onChanged: _onChanged,
              onSubmitted: _search,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: TextButton.icon(
              onPressed: _busy ? null : _here,
              icon: const Icon(Icons.my_location_rounded),
              label: const Text('Utiliser la position du téléphone'),
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text(_error!, style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: _results.length,
              itemBuilder: (context, i) {
                final p = _results[i];
                return ListTile(
                  leading: const Icon(Icons.place_outlined),
                  title: Text(p.name),
                  subtitle: p.detail.isEmpty ? null : Text(p.detail),
                  onTap: () => Navigator.of(context).pop(p),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
