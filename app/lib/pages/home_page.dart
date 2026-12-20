import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models.dart';
import '../services/app_state.dart';
import '../widgets/common.dart';
import 'add_frame.dart';
import 'app_settings_page.dart';
import 'frame_page.dart';
import 'send_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  void initState() {
    super.initState();
    app.refreshAll();
  }

  Future<void> _pickAndSend() async {
    if (app.frames.isEmpty) {
      showMessage(context, "Ajoutez d'abord un cadre.");
      return;
    }
    final files = await ImagePicker().pickMultiImage(requestFullMetadata: false, limit: 30);
    if (files.isEmpty || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SendPage(paths: files.map((f) => f.path).toList()),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final frames = app.frames;
        return Scaffold(
          appBar: AppBar(
            title: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('TeleInk'),
              SizedBox(height: 4),
              SpectraBar(width: 72, height: 4),
            ]),
            actions: [
              IconButton(
                tooltip: 'Ajouter un cadre',
                icon: const Icon(Icons.add_circle_outline_rounded),
                onPressed: () => showAddFrameSheet(context),
              ),
              IconButton(
                tooltip: 'Réglages',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const AppSettingsPage())),
              ),
            ],
          ),
          floatingActionButton: frames.isEmpty
              ? null
              : FloatingActionButton.extended(
                  onPressed: _pickAndSend,
                  icon: const Icon(Icons.add_photo_alternate_rounded),
                  label: const Text('Envoyer des photos'),
                ),
          body: frames.isEmpty
              ? EmptyState(
                  icon: Icons.photo_library_outlined,
                  title: 'Aucun cadre pour le moment',
                  message:
                      'Configurez un cadre à côté de vous, ou touchez le lien d’invitation reçu d’un proche.',
                  action: FilledButton.icon(
                    onPressed: () => showAddFrameSheet(context),
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('Ajouter un cadre'),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: app.refreshAll,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
                    itemCount: frames.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 14),
                    itemBuilder: (context, i) => _FrameCard(ref: frames[i]),
                  ),
                ),
        );
      },
    );
  }
}

class _FrameCard extends StatelessWidget {
  const _FrameCard({required this.ref});

  final FrameRef ref;

  @override
  Widget build(BuildContext context) {
    final info = app.info(ref.id);
    final err = app.error(ref.id);
    final t = Theme.of(context).textTheme;
    final current = info?.currentImage;
    final landscape = info?.settings.landscape ?? false;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => FramePage(frameId: ref.id))),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            SizedBox(
              width: landscape ? 112 : 84,
              height: landscape ? 84 : 112,
              child: NetThumb(url: current?.thumbUrl, radius: 10),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(info?.settings.name ?? (ref.name.isEmpty ? 'Cadre photo' : ref.name),
                    style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                if (app.blockedFrom(ref.id))
                  Text('Accès retiré par le propriétaire',
                      style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error))
                else if (app.gone(ref.id))
                  Text('Remis à zéro : à retirer ou à rajouter',
                      style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error))
                else if (err != null)
                  Text(err, style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error))
                else if (info == null)
                  Text('Chargement…', style: t.bodySmall)
                else ...[
                  Text(statusLine(info), style: t.bodySmall),
                  const SizedBox(height: 8),
                  Row(children: [
                    BatteryBadge(status: info.status),
                    const SizedBox(width: 12),
                    if (info.status.fails > 0) ...[
                      Icon(Icons.wifi_off_rounded, size: 18, color: Theme.of(context).colorScheme.error),
                      const SizedBox(width: 12),
                    ],
                    if (info.queue.isNotEmpty)
                      Text('${info.queue.length} en attente',
                          style: t.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ]),
                ],
              ]),
            ),
            const Icon(Icons.chevron_right_rounded),
          ]),
        ),
      ),
    );
  }
}
