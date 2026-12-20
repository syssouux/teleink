import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../imaging/photo_loader.dart';
import '../imaging/pipeline.dart';
import '../models.dart';
import '../services/api.dart';
import '../services/app_state.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'terms_page.dart';

const _maxPhotos = 30;
const _maxZoom = 3.0; // par rapport à « la photo remplit la zone »
const _snapLoss = 0.08; // même règle que le traitement (pipeline.dart)

/// Caractères que le cadre sait afficher : latin (accents compris), ponctuation,
/// symboles et émojis (séquences composées, drapeaux, touches 1️⃣ comprises).
final captionChars = FilteringTextInputFormatter.allow(RegExp(
  r'[\u0020-\u017F\u2000-\u2BFF\u3030\u303D\u3297\u3299\uFE0E\uFE0F\u20E3'
  r'\u{1F000}-\u{1FAFF}\u{E0020}-\u{E007F}]',
  unicode: true,
));

/// Le cadre garde 180 octets par message (un émoji en prend 4, une famille 18).
class Utf8Limit extends TextInputFormatter {
  const Utf8Limit(this.max);
  final int max;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      utf8.encode(newValue.text).length <= max ? newValue : oldValue;
}

/// Cadrage d'une photo pour un format : zoom (1 = la photo remplit la zone,
/// moins = photo entière avec des bandes blanches) et point de la photo placé
/// au centre de la zone (en fractions de la photo).
class _Framing {
  double zoom = 1;
  Offset center = const Offset(0.5, 0.5);

  void reset() {
    zoom = 1;
    center = const Offset(0.5, 0.5);
  }
}

/// Une photo du lot, avec un cadrage par format (portrait 3:4 / paysage 4:3).
class _Item {
  _Item(this.draft) : landscape = draft.width > draft.height;

  final PhotoDraft draft;
  final TextEditingController caption = TextEditingController(); // message (facultatif)
  bool landscape;
  final _Framing _portrait = _Framing();
  final _Framing _landscape = _Framing();

  _Framing get framing => landscape ? _landscape : _portrait;
}

/// Géométrie du cadrage d'une photo [imgW] x [imgH] dans une zone [box].
class _Layout {
  factory _Layout(double imgW, double imgH, Size box, _Framing f) {
    final cover = math.max(box.width / imgW, box.height / imgH);
    final contain = math.min(box.width / imgW, box.height / imgH);
    final minZoom = contain / cover;
    final zoom = f.zoom.clamp(minZoom, _maxZoom).toDouble();
    final iw = imgW * cover * zoom, ih = imgH * cover * zoom;
    return _Layout._(box, cover, minZoom, zoom, iw, ih, _origin(box.width, iw, f.center.dx),
        _origin(box.height, ih, f.center.dy));
  }

  _Layout._(this.box, this.cover, this.minZoom, this.zoom, this.iw, this.ih, this.ox, this.oy);

  final Size box;
  final double cover; // échelle pour laquelle la photo remplit juste la zone
  final double minZoom; // photo entière visible
  final double zoom;
  final double iw, ih; // taille affichée de la photo
  final double ox, oy; // position de son coin haut gauche dans la zone

  /// Plus petite qu'un côté : centrée ; sinon elle couvre toujours la zone.
  static double _origin(double win, double size, double c) {
    if (size <= win) return (win - size) / 2;
    return (win / 2 - c * size).clamp(win - size, 0.0).toDouble();
  }

  Offset get center => Offset((box.width / 2 - ox) / iw, (box.height / 2 - oy) / ih);

  /// Partie de la photo visible dans la zone, en fractions de la photo.
  CropRect get crop {
    final l = math.max(0.0, -ox) / iw;
    final r = math.min(iw, box.width - ox) / iw;
    final t = math.max(0.0, -oy) / ih;
    final b = math.min(ih, box.height - oy) / ih;
    return CropRect(l, t, r - l, b - t);
  }

  /// Écart de format entre la partie visible et la zone (0 = elle la remplit).
  double get loss {
    // partie de la zone couverte par la photo
    final vw = math.min(ox + iw, box.width) - math.max(ox, 0.0);
    final vh = math.min(oy + ih, box.height) - math.max(oy, 0.0);
    final ratio = (vw / vh) / (box.width / box.height);
    return 1 - math.min(ratio, 1 / ratio);
  }
}

/// Envoi d'une ou plusieurs photos vers un ou plusieurs cadres.
/// Ouvert depuis l'appli (galerie) ou depuis le menu « Partager » du téléphone.
///
/// Volontairement simple : on recadre (pincer, glisser), on choisit les cadres,
/// on envoie. Le traitement des couleurs est automatique ; le téléphone prépare
/// la photo dans les deux sens et le serveur donne à chaque cadre celle qui lui
/// correspond.
class SendPage extends StatefulWidget {
  const SendPage({super.key, required this.paths, this.preselect});

  final List<String> paths;
  final Set<String>? preselect;

  @override
  State<SendPage> createState() => _SendPageState();
}

class _SendPageState extends State<SendPage> {
  final List<_Item> _items = [];
  bool _loading = true;
  int _loadedCount = 0;
  int _skipped = 0;

  late Set<String> _selected;
  bool _toCarousel = false;
  int _index = 0;

  // Geste de recadrage en cours
  double _gestureZoom = 1;
  bool _touched = false;

  // Envoi
  bool _sending = false;
  int _done = 0;
  int _total = 0;
  String _step = '';

  @override
  void initState() {
    super.initState();
    final known = app.frames.map((f) => f.id).toSet();
    final pre = (widget.preselect ?? app.lastSelection).intersection(known);
    _selected = pre.isNotEmpty ? pre : (known.length == 1 ? known : <String>{});
    for (final id in known) {
      if (app.info(id) == null) app.refresh(id);
    }
    _load();
  }

  @override
  void dispose() {
    for (final i in _items) {
      i.draft.dispose();
      i.caption.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final paths = widget.paths.take(_maxPhotos).toList();
    for (final p in paths) {
      try {
        final d = await loadDraft(p);
        if (!mounted) {
          d.dispose();
          return;
        }
        setState(() => _items.add(_Item(d)));
      } catch (_) {
        _skipped++;
      }
      if (mounted) setState(() => _loadedCount++);
    }
    if (!mounted) return;
    setState(() => _loading = false);
    if (widget.paths.length > _maxPhotos) {
      showMessage(context, 'Seules les $_maxPhotos premières photos sont envoyées.');
    }
    if (_skipped > 0) {
      showMessage(context, '$_skipped photo(s) illisible(s) ignorée(s)', error: true);
    }
  }

  _Item? get _current => _items.isEmpty ? null : _items[_index.clamp(0, _items.length - 1)];

  /// Taille native du panneau (identique pour tous les reTerminal E1004).
  (int, int) get _native {
    for (final id in _selected) {
      final i = app.info(id);
      if (i != null) return (i.width, i.height);
    }
    return (1200, 1600);
  }

  /// Format (largeur / hauteur) de la zone de recadrage.
  double _aspect(bool landscape) {
    final (w, h) = _native;
    final portrait = math.min(w, h) / math.max(w, h);
    return landscape ? 1 / portrait : portrait;
  }

  /// Cadres sélectionnés dont ce téléphone est propriétaire.
  List<FrameInfo> get _ownedSelected => [
        for (final id in _selected)
          if (app.info(id)?.isOwner ?? false) app.info(id)!,
      ];

  /// Un des cadres choisis affichera un bandeau en bas de cette photo.
  bool _bandFor(_Item item) {
    final withCaption = item.caption.text.trim().isNotEmpty;
    for (final id in _selected) {
      final i = app.info(id);
      if (i != null && i.settings.bandFor(withCaption: withCaption)) return true;
    }
    return false;
  }

  CropRect _cropOf(_Item item) {
    final a = _aspect(item.landscape);
    return _Layout(item.draft.width.toDouble(), item.draft.height.toDouble(), Size(1000 * a, 1000), item.framing)
        .crop;
  }

  // ------------------------------------------------------------------ envoi

  Future<bool> _askSenderName() async {
    if (app.senderName.isNotEmpty) return true;
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Votre prénom'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Il accompagne vos photos dans l’appli de vos proches.'),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(hintText: 'ex. Léa'),
            onSubmitted: (v) => Navigator.of(d).pop(v),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(''), child: const Text('Passer')),
          FilledButton(onPressed: () => Navigator.of(d).pop(ctrl.text), child: const Text('OK')),
        ],
      ),
    );
    if (res == null) return false;
    if (res.trim().isNotEmpty) await app.setPreferences(sender: res.trim());
    return true;
  }

  Future<void> _send() async {
    if (_items.isEmpty || _selected.isEmpty || _sending) return;
    if (!await ensureTermsAccepted(context)) return;
    if (!mounted) return;
    if (!await _askSenderName()) return;
    if (!mounted) return;

    setState(() {
      _sending = true;
      _done = 0;
      _total = _items.length;
      _step = 'Connexion aux cadres…';
    });

    final frames = <FrameInfo>[];
    final failures = <String>[];
    for (final id in _selected) {
      final info = await app.refresh(id) ?? app.info(id);
      if (info == null) {
        final name = app.frame(id)?.name ?? '';
        failures.add('${name.isEmpty ? 'Cadre' : name} : injoignable');
      } else {
        frames.add(info);
      }
    }
    if (frames.isEmpty) {
      if (mounted) {
        setState(() => _sending = false);
        showMessage(context, failures.join('\n'), error: true);
      }
      return;
    }
    await app.rememberSelection(_selected);

    final ref = frames.first;
    final queued = <String, int>{}; // cadre -> photos ajoutées à la pile
    final carousel = <String, int>{}; // cadre -> photos ajoutées au carrousel
    final firstShow = <String, int>{}; // cadre -> 1re date d'affichage prévue
    var sent = 0;

    for (var ii = 0; ii < _items.length; ii++) {
      final item = _items[ii];
      final label = _items.length > 1 ? 'la photo ${ii + 1}/${_items.length}' : 'la photo';
      if (mounted) setState(() => _step = 'Préparation de $label…');

      PreparedPhoto prepared;
      Uint8List thumb;
      try {
        final px = await decodePixels(item.draft.bytes);
        prepared = await preparePhoto(px, _cropOf(item),
            nativeWidth: ref.width, nativeHeight: ref.height, palette: ref.palette);
        // Vignette sous la limite du plus exigeant des serveurs choisis
        final thumbMax = frames.map((f) => f.maxThumbBytes).reduce(math.min);
        thumb = await rgbaToJpeg(prepared.thumb, prepared.thumbWidth, prepared.thumbHeight);
        for (final q in const [70, 55, 40]) {
          if (thumb.length <= thumbMax) break;
          thumb = await rgbaToJpeg(prepared.thumb, prepared.thumbWidth, prepared.thumbHeight, quality: q);
        }
      } catch (e) {
        failures.add('${_items.length > 1 ? 'Photo ${ii + 1}' : 'Photo'} : préparation impossible ($e)');
        if (mounted) setState(() => _done++);
        continue;
      }

      if (mounted) setState(() => _step = 'Envoi de $label…');
      for (var fi = 0; fi < frames.length; fi++) {
        final f = frames[fi];
        final toCarousel = _toCarousel && f.isOwner;
        final heaviest = math.max(prepared.portrait.length, prepared.landscape.length);
        if (heaviest > f.maxPhotoBytes || thumb.length > f.maxThumbBytes) {
          failures.add('${f.settings.name} : photo trop lourde pour ce serveur '
              '(${(heaviest + 1023) ~/ 1024} Ko, ${f.maxPhotoBytes ~/ 1024} Ko au plus)');
          continue;
        }
        try {
          final r = await TeleInkApi.upload(
            server: f.server,
            frameId: f.id,
            portrait: prepared.portrait,
            landscape: prepared.landscape,
            thumb: thumb,
            sender: app.senderName,
            caption: item.caption.text.trim(),
            toCarousel: toCarousel,
          );
          app.storeInfo(r.frame);
          frames[fi] = r.frame;
          sent++;
          if (toCarousel) {
            carousel[f.id] = (carousel[f.id] ?? 0) + 1;
          } else {
            queued[f.id] = (queued[f.id] ?? 0) + 1;
            final at = r.frame.imageById(r.imageId)?.showAt;
            final prev = firstShow[f.id];
            if (at != null && (prev == null || at < prev)) firstShow[f.id] = at;
          }
        } on ApiException catch (e) {
          failures.add('${f.settings.name} : ${e.message}');
        } catch (e) {
          failures.add('${f.settings.name} : $e');
        }
      }
      if (mounted) setState(() => _done++);
    }

    if (!mounted) return;
    setState(() => _sending = false);
    await _showSummary(sent, frames, queued, carousel, firstShow, _dedupe(failures));
  }

  static List<String> _dedupe(List<String> l) => l.toSet().toList();

  Future<void> _showSummary(int sent, List<FrameInfo> frames, Map<String, int> queued, Map<String, int> carousel,
      Map<String, int> firstShow, List<String> failures) async {
    final t = Theme.of(context).textTheme;
    final lines = <String>[];
    for (final f in frames) {
      final q = queued[f.id] ?? 0;
      final c = carousel[f.id] ?? 0;
      if (q > 0) {
        final at = firstShow[f.id];
        lines.add(at == null
            ? '« ${f.settings.name} » : ${q > 1 ? '$q photos en attente' : 'photo en attente'}'
            : '« ${f.settings.name} » : à l’écran ${whenFr(at)}${q > 1 ? ', puis une par jour' : ''}');
      }
      if (c > 0) {
        lines.add('« ${f.settings.name} » : ${c > 1 ? '$c photos ajoutées' : 'ajoutée'} au carrousel');
      }
    }
    final success = sent > 0;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        icon: Icon(success ? Icons.check_circle_rounded : Icons.error_outline_rounded,
            size: 48, color: success ? Colors.green : Theme.of(d).colorScheme.error),
        title: Text(success ? (_items.length > 1 ? 'Photos envoyées !' : 'Photo envoyée !') : 'Envoi impossible'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(l)),
            if (queued.isNotEmpty)
              Text('Un appui sur le bouton « rafraîchir » du cadre l’affiche tout de suite.', style: t.bodySmall),
            for (final f in failures)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(f, style: TextStyle(color: Theme.of(d).colorScheme.error)),
              ),
          ]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.of(d).pop(), child: const Text('OK'))],
      ),
    );
    if (success && mounted) Navigator.of(context).pop();
  }

  // --------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_sending,
      child: ListenableBuilder(
        listenable: app,
        builder: (context, _) => Scaffold(
          appBar: AppBar(
            title: Text(_items.length > 1 ? 'Envoyer ${_items.length} photos' : 'Envoyer la photo'),
          ),
          body: _loading && _items.isEmpty
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text('Ouverture des photos… ${_loadedCount + 1}/${widget.paths.length.clamp(1, _maxPhotos)}'),
                  ]),
                )
              : _items.isEmpty
                  ? EmptyState(
                      icon: Icons.broken_image_outlined,
                      title: 'Aucune photo lisible',
                      message: 'Essayez avec une autre photo.',
                      action:
                          OutlinedButton(onPressed: () => Navigator.of(context).maybePop(), child: const Text('Retour')),
                    )
                  : _editor(context),
          bottomNavigationBar: _items.isEmpty ? null : _bottomBar(context),
        ),
      ),
    );
  }

  Widget _editor(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final item = _current!;
    final size = MediaQuery.of(context).size;
    final boxHeight = (size.height * 0.46).clamp(240.0, 560.0);
    final owned = _ownedSelected;
    final layout0 = _Layout(item.draft.width.toDouble(), item.draft.height.toDouble(),
        Size(1000 * _aspect(item.landscape), 1000), item.framing);
    final canShowWhole = layout0.minZoom < 1 - _snapLoss;
    final showingWhole = layout0.zoom < 1;

    return Column(children: [
      // --- Recadrage : pincer pour zoomer, glisser pour déplacer
      SizedBox(
        height: boxHeight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Center(
            child: AspectRatio(
              aspectRatio: _aspect(item.landscape),
              child: Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(color: const Color(0xFF2B2622), borderRadius: BorderRadius.circular(12)),
                child: ClipRRect(borderRadius: BorderRadius.circular(3), child: _cropBox(item)),
              ),
            ),
          ),
        ),
      ),
      // --- Format et photo entière
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('Portrait'), icon: Icon(Icons.crop_portrait_rounded)),
              ButtonSegment(value: true, label: Text('Paysage'), icon: Icon(Icons.crop_landscape_rounded)),
            ],
            selected: {item.landscape},
            onSelectionChanged: _sending ? null : (v) => setState(() => item.landscape = v.first),
          ),
          const Spacer(),
          if (canShowWhole)
            TextButton.icon(
              onPressed: _sending
                  ? null
                  : () => setState(() {
                        if (showingWhole) {
                          item.framing.zoom = 1;
                        } else {
                          item.framing.zoom = layout0.minZoom;
                        }
                      }),
              icon: Icon(showingWhole ? Icons.crop_rounded : Icons.fit_screen_rounded, size: 20),
              label: Text(showingWhole ? 'Remplir' : 'Entière'),
            ),
        ]),
      ),
      // --- Message (facultatif), affiché dans le bandeau du cadre
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: TextField(
          key: ObjectKey(item),
          controller: item.caption,
          enabled: !_sending,
          maxLength: 80,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [captionChars, const Utf8Limit(180)],
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.chat_bubble_outline_rounded),
            hintText: 'Un petit mot avec la photo (facultatif) 🙂',
            counterText: '',
            isDense: true,
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
      // --- Bandeau des photos
      if (_items.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: SizedBox(
            height: 66,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final selected = i == _index;
                return GestureDetector(
                  onTap: () => setState(() => _index = i),
                  child: Stack(clipBehavior: Clip.none, children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: selected ? scheme.primary : Colors.transparent, width: 3),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(7),
                        child: RawImage(image: _items[i].draft.preview, fit: BoxFit.cover),
                      ),
                    ),
                    if (selected && !_sending)
                      Positioned(
                        right: -6,
                        top: -6,
                        child: GestureDetector(
                          onTap: () => _remove(i),
                          child: const CircleAvatar(
                            radius: 11,
                            backgroundColor: Colors.black87,
                            child: Icon(Icons.close_rounded, size: 14, color: Colors.white),
                          ),
                        ),
                      ),
                  ]),
                );
              },
            ),
          ),
        ),
      // --- Cadres et destination
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
          const SectionTitle('Envoyer sur'),
          if (app.frames.isEmpty)
            Text('Aucun cadre : ajoutez-en un depuis l’accueil.', style: t.bodyMedium)
          else
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final f in app.frames)
                FilterChip(
                  label: Text(app.info(f.id)?.settings.name ?? (f.name.isEmpty ? 'Cadre photo' : f.name)),
                  avatar: Icon(
                    (app.info(f.id)?.settings.landscape ?? false)
                        ? Icons.crop_landscape_rounded
                        : Icons.crop_portrait_rounded,
                    size: 18,
                  ),
                  selected: _selected.contains(f.id),
                  onSelected: _sending
                      ? null
                      : (v) => setState(() {
                            if (v) {
                              _selected.add(f.id);
                            } else {
                              _selected.remove(f.id);
                            }
                          }),
                ),
            ]),
          if (owned.isNotEmpty) ...[
            const SizedBox(height: 18),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Photo du jour'), icon: Icon(Icons.today_rounded)),
                ButtonSegment(value: true, label: Text('Carrousel'), icon: Icon(Icons.view_carousel_rounded)),
              ],
              selected: {_toCarousel},
              onSelectionChanged: _sending ? null : (v) => setState(() => _toCarousel = v.first),
            ),
            const SizedBox(height: 8),
            Text(
              _toCarousel
                  ? 'Rejoint les photos qui défilent sur le cadre, sans passer devant la photo du jour.'
                  : 'S’affiche au prochain rendez-vous quotidien (une photo par jour), puis rejoint le carrousel.',
              style: t.bodySmall,
            ),
            if (_toCarousel && owned.length < _selected.length)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Sur les cadres des autres, elle sera photo du jour.', style: t.bodySmall),
              ),
            if (_toCarousel && owned.any((f) => !f.settings.carousel))
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Le carrousel est désactivé dans les réglages de ce cadre.',
                    style: t.bodySmall?.copyWith(color: scheme.error)),
              ),
          ] else if (_selected.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Elle s’affichera au prochain rendez-vous quotidien du cadre (une photo par jour).',
                style: t.bodySmall),
          ],
        ]),
      ),
    ]);
  }

  void _remove(int i) {
    setState(() {
      final it = _items.removeAt(i);
      it.draft.dispose();
      if (_index >= _items.length) _index = _items.length - 1;
      if (_index < 0) _index = 0;
    });
  }

  Widget _cropBox(_Item item) {
    final img = item.draft.preview;
    final w = item.draft.width.toDouble(), h = item.draft.height.toDouble();
    final band = _bandFor(item);
    final cap = item.caption.text.trim();
    return LayoutBuilder(builder: (context, constraints) {
      final box = Size(constraints.maxWidth, constraints.maxHeight);
      final l = _Layout(w, h, box, item.framing);
      // hauteur approximative du bandeau du cadre (≈ 150 px sur 1 600)
      final bandH = box.height * (item.landscape ? 0.12 : 0.095) * (cap.length > 40 ? 1.35 : 1.0);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: _sending ? null : () => setState(() => item.framing.reset()),
        onScaleStart: _sending
            ? null
            : (d) {
                _gestureZoom = l.zoom;
                if (!_touched) setState(() => _touched = true);
              },
        onScaleUpdate: _sending
            ? null
            : (d) {
                final before = _Layout(w, h, box, item.framing);
                final zoom = (_gestureZoom * d.scale).clamp(before.minZoom, _maxZoom).toDouble();
                // le point de la photo qui était sous les doigts y reste
                final prev = d.localFocalPoint - d.focalPointDelta;
                final px = (prev.dx - before.ox) / before.iw;
                final py = (prev.dy - before.oy) / before.ih;
                final iw = w * before.cover * zoom, ih = h * before.cover * zoom;
                final ox = d.localFocalPoint.dx - px * iw;
                final oy = d.localFocalPoint.dy - py * ih;
                final next = _Framing()
                  ..zoom = zoom
                  ..center = Offset((box.width / 2 - ox) / iw, (box.height / 2 - oy) / ih);
                final clamped = _Layout(w, h, box, next);
                setState(() {
                  item.framing.zoom = clamped.zoom;
                  item.framing.center = clamped.center;
                });
              },
        onScaleEnd: _sending
            ? null
            : (_) {
                // presque plein cadre : le traitement remplirait l'écran, on montre la même chose
                final now = _Layout(w, h, box, item.framing);
                if (now.zoom < 1 && now.loss <= _snapLoss) setState(() => item.framing.zoom = 1);
              },
        child: Stack(children: [
          const Positioned.fill(child: ColoredBox(color: Colors.white)),
          Positioned(
            left: l.ox,
            top: l.oy,
            width: l.iw,
            height: l.ih,
            child: RawImage(image: img, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
          ),
          if (band)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: bandH,
              child: IgnorePointer(
                child: Container(
                  color: Colors.white.withValues(alpha: 0.85),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    cap.isNotEmpty ? '« $cap »' : 'Bandeau du cadre (date, météo)',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.black87, fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
          if (!_touched)
            Positioned(
              left: 0,
              right: 0,
              bottom: band ? bandH + 8 : 10,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                    child: const Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.touch_app_rounded, size: 15, color: Colors.white),
                      SizedBox(width: 6),
                      Text('Pincez pour zoomer · glissez pour cadrer',
                          style: TextStyle(color: Colors.white, fontSize: 12)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      );
    });
  }

  Widget _bottomBar(BuildContext context) {
    final n = _selected.length;
    final label = n == 0
        ? 'Choisissez un cadre'
        : (n == 1
            ? 'Envoyer sur « ${app.info(_selected.first)?.settings.name ?? app.frame(_selected.first)?.name ?? 'le cadre'} »'
            : 'Envoyer sur $n cadres');
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_sending) ...[
            LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
            const SizedBox(height: 8),
            Text(_step),
            const SizedBox(height: 8),
          ],
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: n == 0 || _sending || _loading ? null : _send,
              icon: const Icon(Icons.send_rounded),
              label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ]),
      ),
    );
  }
}
