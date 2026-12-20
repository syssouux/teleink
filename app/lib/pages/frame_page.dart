import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../models.dart';
import '../services/api.dart';
import '../services/app_state.dart';
import '../theme.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'frame_settings_page.dart';
import 'send_page.dart';

/// Un cadre : ce qui est affiché, les photos à venir (la pile) et le carrousel.
///
/// Le propriétaire (le téléphone qui a installé le cadre) le règle et gère le
/// carrousel ; les invités envoient des photos et peuvent retirer les leurs.
class FramePage extends StatefulWidget {
  const FramePage({super.key, required this.frameId});

  final String frameId;

  @override
  State<FramePage> createState() => _FramePageState();
}

class _FramePageState extends State<FramePage> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    app.refresh(widget.frameId);
  }

  FrameRef? get _ref => app.frame(widget.frameId);

  Future<void> _share(FrameInfo f) async {
    final text = 'Je t’invite sur le cadre photo « ${f.settings.name} » : '
        'touche ce lien pour l’ajouter dans l’appli TeleInk et y envoyer tes photos.\n'
        '${f.joinUrl}';
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(ShareParams(
      text: text,
      subject: 'Cadre photo TeleInk',
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    ));
  }

  Future<void> _send() async {
    final files = await ImagePicker().pickMultiImage(requestFullMetadata: false, limit: 30);
    if (files.isEmpty || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SendPage(paths: files.map((f) => f.path).toList(), preselect: {widget.frameId}),
    ));
    await app.refresh(widget.frameId);
  }

  Future<void> _forget() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Retirer ce cadre de l’appli ?'),
        content: const Text('Le cadre continue de fonctionner. Vous pourrez le rajouter avec un lien d’invitation.'),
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

  Future<void> _delete(FrameInfo f, FrameImage img) async {
    final ref = _ref;
    if (ref == null) return;
    setState(() => _busy = true);
    try {
      app.storeInfo(await TeleInkApi.deleteImage(ref.server, f.id, img.id));
      if (mounted) showMessage(context, 'Photo retirée');
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// « Afficher sur le cadre » : à la prochaine synchronisation du cadre.
  Future<void> _showOnFrame(FrameInfo f, FrameImage img, {bool cancel = false}) async {
    final ref = _ref;
    if (ref == null) return;
    setState(() => _busy = true);
    try {
      app.storeInfo(await TeleInkApi.showImage(ref.server, f.id, img.id, cancel: cancel));
      if (!mounted) return;
      if (cancel) {
        showMessage(context, 'Demande annulée');
      } else {
        await showDialog<void>(
          context: context,
          builder: (d) => AlertDialog(
            icon: const Icon(Icons.cast_rounded, size: 40),
            title: const Text('Photo demandée'),
            content: const Text(
              'Le cadre l’affichera à sa prochaine synchronisation, puis le carrousel reprendra à partir d’elle.\n\n'
              'Pour la voir tout de suite : appuyez sur le bouton « rafraîchir » du cadre.',
            ),
            actions: [FilledButton(onPressed: () => Navigator.of(d).pop(), child: const Text('OK'))],
          ),
        );
      }
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Nouveau message pour une photo déjà envoyée (vide : sans message).
  Future<void> _editCaption(FrameInfo f, FrameImage img) async {
    final ref = _ref;
    if (ref == null) return;
    final ctl = TextEditingController(text: img.caption);
    final text = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Message de la photo'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: ctl,
            autofocus: true,
            maxLength: 80,
            textCapitalization: TextCapitalization.sentences,
            inputFormatters: [captionChars, const Utf8Limit(180)],
            decoration: const InputDecoration(
              hintText: 'Un petit mot avec la photo 🙂',
              prefixIcon: Icon(Icons.chat_bubble_outline_rounded),
            ),
            onSubmitted: (v) => Navigator.of(d).pop(v),
          ),
          Text('Affiché dans le bandeau du cadre (si l’option est activée). Laissez vide pour l’effacer.',
              style: Theme.of(d).textTheme.bodySmall),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.of(d).pop(ctl.text), child: const Text('Enregistrer')),
        ],
      ),
    );
    // (libéré après l'animation de fermeture du dialogue, qui l'utilise encore)
    Future<void>.delayed(const Duration(seconds: 1), ctl.dispose);
    if (text == null || text.trim() == img.caption || !mounted) return;
    setState(() => _busy = true);
    try {
      app.storeInfo(await TeleInkApi.setCaption(ref.server, f.id, img.id, text.trim()));
      if (mounted) {
        showMessage(context, 'Message enregistré : le cadre le reprend à sa prochaine synchronisation');
      }
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _reasons = [
    ('inappropriate', 'Contenu choquant ou inapproprié'),
    ('privacy', 'Atteinte à la vie privée'),
    ('other', 'Autre raison'),
  ];

  Future<void> _report(FrameInfo f, FrameImage img) async {
    final ref = _ref;
    if (ref == null) return;
    var reason = 'inappropriate';
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Signaler cette photo'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (value, label) in _reasons)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(reason == value ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                  title: Text(label),
                  onTap: () => setD(() => reason = value),
                ),
              TextField(
                controller: note,
                maxLength: 300,
                maxLines: 3,
                minLines: 1,
                decoration: const InputDecoration(labelText: 'Précision (facultatif)'),
              ),
              const SizedBox(height: 4),
              Text(
                'Le propriétaire du cadre et l’administrateur du serveur seront prévenus. '
                'L’expéditeur ne saura pas qui a signalé la photo.',
                style: Theme.of(d).textTheme.bodySmall,
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Signaler')),
          ],
        ),
      ),
    );
    final text = note.text.trim();
    Future<void>.delayed(const Duration(seconds: 1), note.dispose);
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      app.storeInfo(await TeleInkApi.reportImage(ref.server, f.id, img.id, reason: reason, note: text));
      if (mounted) showMessage(context, 'Merci : la photo a été signalée');
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _block(FrameInfo f, FrameImage img) async {
    final ref = _ref;
    if (ref == null) return;
    final who = img.sender.isEmpty ? 'cet expéditeur' : img.sender;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Bloquer $who ?'),
        content: const Text(
          'Toutes ses photos seront retirées du cadre, et son appli n’aura plus accès au cadre : '
          'ni pour le voir, ni pour y envoyer des photos. Vous pourrez le débloquer dans les réglages du cadre.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Annuler')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(d).colorScheme.error),
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Bloquer'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      app.storeInfo(await TeleInkApi.blockSender(ref.server, f.id, img.id));
      if (mounted) showMessage(context, 'Expéditeur bloqué, ses photos sont retirées');
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openImage(FrameInfo f, FrameImage img) {
    final isCurrent = f.current == img.id;
    final where = isCurrent
        ? 'Affichée en ce moment'
        : img.queued
            ? (img.showAt == null
                ? 'En attente (n°${(img.queuePosition ?? 0) + 1})'
                : 'Photo du jour ${whenFr(img.showAt!)}')
            : img.inCarousel
                ? [
                    'Carrousel${img.carouselNumber == null ? '' : ', n°${img.carouselNumber}'}',
                    if (img.shownCount > 0) 'affichée ${img.shownCount} fois',
                  ].join(' · ')
                : 'Déjà affichée';
    final canDelete = f.canDelete(img);
    final requested = f.showRequest == img.id;
    final canShow = f.canShow && f.canEdit(img) && img.inCarousel && !isCurrent;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(sheet).size.height * 0.5),
              child: NetThumb(url: img.thumbUrl, fit: BoxFit.contain),
            ),
            const SizedBox(height: 12),
            Text(
              [
                if (img.mine) 'Envoyée par vous' else if (img.sender.isNotEmpty) 'Envoyée par ${img.sender}',
                'le ${dateFr(img.createdAt)}',
              ].join(' '),
              style: Theme.of(sheet).textTheme.bodyMedium,
            ),
            if (img.caption.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('« ${img.caption} »',
                    style: Theme.of(sheet).textTheme.titleMedium?.copyWith(fontStyle: FontStyle.italic)),
              ),
            Text(where, style: Theme.of(sheet).textTheme.bodySmall),
            if (requested && !isCurrent)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Affichage demandé : un appui sur le bouton « rafraîchir » du cadre l’affiche tout de suite.',
                    style: Theme.of(sheet).textTheme.bodySmall?.copyWith(color: TkColors.blue)),
              ),
            if (canShow || f.canEdit(img)) ...[
              const SizedBox(height: 14),
              Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
                if (canShow)
                  requested
                      ? OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(sheet).pop();
                            _showOnFrame(f, img, cancel: true);
                          },
                          icon: const Icon(Icons.cancel_schedule_send_rounded),
                          label: const Text('Annuler la demande'),
                        )
                      : FilledButton.icon(
                          onPressed: () {
                            Navigator.of(sheet).pop();
                            _showOnFrame(f, img);
                          },
                          icon: const Icon(Icons.cast_rounded),
                          label: const Text('Afficher sur le cadre'),
                        ),
                if (f.canEdit(img))
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(sheet).pop();
                      _editCaption(f, img);
                    },
                    icon: const Icon(Icons.edit_note_rounded),
                    label: Text(img.caption.isEmpty ? 'Ajouter un message' : 'Modifier le message'),
                  ),
              ]),
            ],
            if (f.isOwner && img.reports > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Icon(Icons.flag_rounded, size: 18, color: Theme.of(sheet).colorScheme.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      img.reports > 1 ? 'Signalée par ${img.reports} membres du cadre' : 'Signalée par un membre du cadre',
                      style: Theme.of(sheet).textTheme.bodySmall?.copyWith(color: Theme.of(sheet).colorScheme.error),
                    ),
                  ),
                ]),
              ),
            if (canDelete) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(foregroundColor: Theme.of(sheet).colorScheme.error),
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: sheet,
                    builder: (d) => AlertDialog(
                      title: const Text('Retirer cette photo ?'),
                      content: const Text('Elle disparaîtra du cadre et de la liste.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Annuler')),
                        FilledButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('Retirer')),
                      ],
                    ),
                  );
                  if (ok == true && sheet.mounted) {
                    Navigator.of(sheet).pop();
                    await _delete(f, img);
                  }
                },
                icon: const Icon(Icons.delete_outline_rounded),
                label: const Text('Retirer du cadre'),
              ),
            ],
            if (!img.mine || img.canBlock) ...[
              const SizedBox(height: 8),
              Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                if (!img.mine)
                  TextButton.icon(
                    onPressed: img.reportedByMe
                        ? null
                        : () {
                            Navigator.of(sheet).pop();
                            _report(f, img);
                          },
                    icon: const Icon(Icons.flag_outlined),
                    label: Text(img.reportedByMe ? 'Vous l’avez signalée' : 'Signaler'),
                  ),
                if (img.canBlock)
                  TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: Theme.of(sheet).colorScheme.error),
                    onPressed: () {
                      Navigator.of(sheet).pop();
                      _block(f, img);
                    },
                    icon: const Icon(Icons.block_rounded),
                    label: Text(img.sender.isEmpty ? 'Bloquer l’expéditeur' : 'Bloquer ${img.sender}'),
                  ),
              ]),
            ],
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final f = app.info(widget.frameId);
        final ref = _ref;
        final err = app.error(widget.frameId);
        return Scaffold(
          appBar: AppBar(
            title: Text(f?.settings.name ?? ref?.name ?? 'Cadre'),
            actions: [
              if (f != null)
                IconButton(
                  tooltip: 'Inviter un proche',
                  icon: const Icon(Icons.ios_share_rounded),
                  onPressed: () => _share(f),
                ),
              if (f != null && f.isOwner)
                IconButton(
                  tooltip: 'Réglages du cadre',
                  icon: const Icon(Icons.tune_rounded),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => FrameSettingsPage(frameId: widget.frameId)),
                  ),
                )
              else
                PopupMenuButton<String>(
                  onSelected: (_) => _forget(),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'forget', child: Text('Retirer ce cadre de l’appli')),
                  ],
                ),
            ],
            bottom: _busy
                ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator(minHeight: 3))
                : null,
          ),
          floatingActionButton: f == null
              ? null
              : FloatingActionButton.extended(
                  onPressed: _send,
                  icon: const Icon(Icons.add_photo_alternate_rounded),
                  label: const Text('Envoyer des photos'),
                ),
          body: f == null
              ? (app.blockedFrom(widget.frameId)
                  ? EmptyState(
                      icon: Icons.block_rounded,
                      title: 'Accès retiré',
                      message: 'Le propriétaire de ce cadre vous en a retiré l’accès : '
                          'vous ne pouvez plus le voir ni y envoyer de photos.',
                      action: FilledButton.icon(
                        onPressed: () async {
                          await app.removeFrame(widget.frameId);
                          if (context.mounted) Navigator.of(context).maybePop();
                        },
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('Retirer de l’appli'),
                      ),
                    )
                  : app.gone(widget.frameId)
                  ? EmptyState(
                      icon: Icons.restart_alt_rounded,
                      title: 'Cadre remis à zéro',
                      message: 'Ce cadre n’existe plus sur le serveur : il a été remis à zéro '
                          '(bouton maintenu 10 secondes) ou supprimé, avec ses photos. '
                          'S’il a été réinstallé, il faut l’ajouter de nouveau.',
                      action: FilledButton.icon(
                        onPressed: () async {
                          await app.removeFrame(widget.frameId);
                          if (context.mounted) Navigator.of(context).maybePop();
                        },
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('Retirer de l’appli'),
                      ),
                    )
                  : err != null
                  ? EmptyState(
                      icon: Icons.cloud_off_rounded,
                      title: 'Cadre injoignable',
                      message: err,
                      action: OutlinedButton(
                          onPressed: () => app.refresh(widget.frameId), child: const Text('Réessayer')),
                    )
                  : const Center(child: CircularProgressIndicator()))
              : RefreshIndicator(
                  onRefresh: () async {
                    await app.refresh(widget.frameId);
                  },
                  child: _content(f),
                ),
        );
      },
    );
  }

  Widget _content(FrameInfo f) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final current = f.currentImage;
    final queued = f.queuedImages;
    final inCarousel = f.carouselImages;
    final carouselIds = f.carousel.toSet();
    final others = [
      for (final i in f.images)
        if (!i.queued && !carouselIds.contains(i.id)) i,
    ];
    final library = [...inCarousel, ...others];
    final aspect = f.viewWidth / f.viewHeight;

    final storage = f.status.storage;
    return CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
      SliverList(
          delegate: SliverChildListDelegate([
      // --- Affichage actuel
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 380),
                  child: AspectRatio(
                    aspectRatio: aspect,
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2B2622),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: current != null
                          ? ColoredBox(
                              color: Colors.white,
                              child: NetThumb(url: current.thumbUrl, radius: 4, fit: BoxFit.contain),
                            )
                          : ColoredBox(
                              color: const Color(0xFFE9E4DA),
                              child: Center(
                                child: Text(
                                  f.images.isEmpty ? 'Écran d’accueil\nen attente de photos' : 'Bientôt une photo',
                                  textAlign: TextAlign.center,
                                  style: t.bodyMedium?.copyWith(color: TkColors.ink),
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(statusLine(f), style: t.bodyMedium),
              const SizedBox(height: 8),
              Wrap(spacing: 14, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                BatteryBadge(status: f.status),
                if (f.status.fails > 0)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.wifi_off_rounded, size: 18, color: scheme.error),
                    const SizedBox(width: 4),
                    Text('WiFi perdu', style: t.labelMedium?.copyWith(color: scheme.error)),
                  ])
                else if (f.status.rssi != null && f.status.rssi != 0)
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.wifi_rounded, size: 18, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text(f.status.rssi! > -60 ? 'Bon WiFi' : (f.status.rssi! > -75 ? 'WiFi moyen' : 'WiFi faible'),
                        style: t.labelMedium),
                  ]),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(f.isOwner ? Icons.verified_user_rounded : Icons.group_rounded,
                      size: 18, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text(f.isOwner ? 'Vous gérez ce cadre' : 'Invité', style: t.labelMedium),
                ]),
              ]),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () => _share(f),
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: const Text('Inviter un proche'),
              ),
              if (f.status.fails > 0) ...[
                const SizedBox(height: 10),
                Text(
                  'Le cadre n’arrive plus à se connecter (icône WiFi barrée à l’écran) : il continue '
                  'd’afficher ses photos. Pour lui donner un autre WiFi, gardez son bouton appuyé '
                  '5 secondes, puis ${f.isOwner ? 'dans l’appli : « Ajouter un cadre » → « Configurer un cadre »' : 'demandez à la personne qui l’a installé'}.',
                  style: t.bodySmall?.copyWith(color: scheme.error),
                ),
              ],
              if (!f.isOwner) ...[
                const SizedBox(height: 10),
                Text(
                  f.hasOwner
                      ? 'Les réglages et le carrousel sont gérés par la personne qui a installé ce cadre.'
                      : 'Ce cadre n’a pas de propriétaire : réinstallez-le (bouton appuyé 5 s) pour le gérer.',
                  style: t.bodySmall,
                ),
              ],
            ]),
          ),
        ),
      ),

      // --- Pile : photos du jour à venir
      SectionTitle('Photos du jour à venir', trailing: Text('${queued.length}', style: t.labelLarge)),
      if (queued.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            'Aucune photo en attente. Partagez une photo depuis votre galerie vers TeleInk : '
            'elle s’affichera au prochain rendez-vous du cadre (${f.settings.refreshTime}).',
            style: t.bodySmall,
          ),
        )
      else
        SizedBox(
          height: 168,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: queued.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, i) {
              final img = queued[i];
              final when = img.showAt == null ? '' : whenFr(img.showAt!);
              return GestureDetector(
                onTap: () => _openImage(f, img),
                child: SizedBox(
                  width: 120 * (aspect > 1 ? 1.3 : 0.9),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: NetThumb(url: img.thumbUrl, radius: 10)),
                    const SizedBox(height: 4),
                    Text(i == 0 ? 'Prochaine' : 'Puis n°${i + 1}',
                        style: t.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
                    if (when.isNotEmpty) Text(when, style: t.labelSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ]),
                ),
              );
            },
          ),
        ),

      // --- Carrousel (gardé dans le cadre)
      SectionTitle(
        f.settings.carousel ? 'Carrousel' : 'Photos déjà affichées',
        trailing: Text(f.settings.carousel ? '${inCarousel.length} / ${f.carouselMax}' : '${library.length}',
            style: t.labelLarge),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
        child: Text(
          f.settings.carousel
              ? 'Le cadre garde ces photos et en change $_everyText${f.settings.carouselOrder == 'random' ? ', au hasard' : ''}. '
                  'Les photos du jour les rejoignent après leur passage.'
                  '${f.canShow ? ' Les flèches du cadre les font défiler ; touchez une photo pour l’afficher tout de suite.' : ''}'
              : 'Carrousel désactivé : la dernière photo reste affichée.${f.isOwner ? ' Activez-le dans les réglages.' : ''}',
          style: t.bodySmall,
        ),
      ),
      if (storage.totalMb > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: Row(children: [
            Icon(storage.onSd ? Icons.sd_card_rounded : Icons.memory_rounded, size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${storage.onSd ? 'Carte SD' : 'Mémoire interne'} : ${storage.count} photo${storage.count > 1 ? 's' : ''} '
                'dans le cadre${storage.sdUnreadable ? ' · carte SD illisible' : ''}',
                style: t.labelMedium?.copyWith(color: storage.sdUnreadable ? scheme.error : null),
              ),
            ),
          ]),
        ),
      ])),
      if (library.isNotEmpty)
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: aspect > 1 ? 2 : 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: aspect,
            ),
            delegate: SliverChildBuilderDelegate(
              childCount: library.length,
              (context, i) {
                final img = library[i];
                final isCurrent = img.id == f.current;
                return GestureDetector(
                  onTap: () => _openImage(f, img),
                  child: Stack(fit: StackFit.expand, children: [
                    NetThumb(url: img.thumbUrl, radius: 10),
                    if (f.isOwner && img.reports > 0)
                      Positioned(
                        right: 6,
                        top: 6,
                        child: CircleAvatar(
                          radius: 12,
                          backgroundColor: Theme.of(context).colorScheme.error,
                          child: const Icon(Icons.flag_rounded, size: 14, color: Colors.white),
                        ),
                      ),
                    if (isCurrent || img.id == f.showRequest)
                      Positioned(
                        left: 6,
                        top: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                              color: isCurrent ? TkColors.blue : TkColors.ink, borderRadius: BorderRadius.circular(10)),
                          child: Text(isCurrent ? 'À l’écran' : 'Demandée',
                              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    if (img.carouselNumber != null)
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(8)),
                          child: Text('n°${img.carouselNumber}',
                              style: const TextStyle(color: TkColors.ink, fontSize: 11, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    if (img.caption.isNotEmpty)
                      const Positioned(
                        right: 6,
                        bottom: 6,
                        child: CircleAvatar(
                          radius: 12,
                          backgroundColor: Colors.white,
                          child: Icon(Icons.chat_bubble_rounded, size: 14, color: TkColors.ink),
                        ),
                      ),
                  ]),
                );
              },
            ),
          ),
        ),
      SliverList(
          delegate: SliverChildListDelegate([
      // --- Journal
      if (f.history.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 16, 8, 0),
          child: ExpansionTile(
            title: const Text('Journal du cadre'),
            subtitle: Text('Firmware ${f.fw.isEmpty ? '?' : f.fw}'),
            children: [
              for (final h in f.history.take(15))
                ListTile(
                  dense: true,
                  leading: Icon(_reasonIcon(h.reason), size: 20),
                  title: Text('${_reasonLabel(h.reason)} · ${agoFr(h.time)}'),
                  trailing: Text(h.charging ? 'en charge' : (h.batteryPct == null ? '' : '${h.batteryPct} %')),
                ),
            ],
          ),
        ),
      const SizedBox(height: 120),
    ])),
    ]);
  }

  String get _everyText => everyFr(app.info(widget.frameId)?.settings.carouselEvery ?? 1440);

  static IconData _reasonIcon(String r) {
    switch (r) {
      case 'button':
        return Icons.touch_app_rounded;
      case 'refresh':
        return Icons.refresh_rounded;
      case 'boot':
        return Icons.power_settings_new_rounded;
      case 'setup':
        return Icons.bluetooth_rounded;
      default:
        return Icons.schedule_rounded;
    }
  }

  static String _reasonLabel(String r) {
    switch (r) {
      case 'button':
        return 'Bouton';
      case 'refresh':
        return 'Bouton « rafraîchir »';
      case 'boot':
        return 'Démarrage';
      case 'setup':
        return 'Installation';
      default:
        return 'Rendez-vous quotidien';
    }
  }
}
