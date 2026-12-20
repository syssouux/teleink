import 'package:flutter/material.dart';

import '../services/api.dart';
import '../services/app_state.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import 'frame_page.dart';
import 'setup_wizard.dart';

Future<void> showAddFrameSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Ajouter un cadre',
              style: Theme.of(sheet).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          _Choice(
            icon: Icons.bluetooth_searching_rounded,
            title: 'Configurer un cadre',
            subtitle: 'Le cadre affiche « Bonjour ! ». Restez à côté avec le téléphone.',
            onTap: () {
              Navigator.of(sheet).pop();
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupWizardPage()));
            },
          ),
          const SizedBox(height: 10),
          _Choice(
            icon: Icons.key_rounded,
            title: "J'ai reçu une invitation",
            subtitle: 'Touchez simplement le lien reçu. Sinon, saisissez le code (ex. 7KQ2M-XH9WD).',
            onTap: () {
              Navigator.of(sheet).pop();
              showJoinDialog(context);
            },
          ),
        ]),
      ),
    ),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: scheme.primaryContainer,
              child: Icon(icon, color: scheme.onPrimaryContainer),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 2),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Saisie manuelle d'un code (et, en option, de l'adresse du serveur).
Future<void> showJoinDialog(BuildContext context, {String? initialId, String? initialServer}) async {
  final idCtrl = TextEditingController(text: initialId == null ? '' : formatFrameId(initialId));
  final serverCtrl = TextEditingController(text: initialServer ?? app.defaultServer);
  var showServer = app.defaultServer.isEmpty ||
      (initialServer != null && TeleInkApi.normalizeServer(initialServer) != app.defaultServer);
  String? error;
  var busy = false;

  final added = await showDialog<String>(
    context: context,
    builder: (dialog) => StatefulBuilder(builder: (dialog, setLocal) {
      Future<void> submit() async {
        final id = normalizeFrameId(idCtrl.text);
        if (!isValidFrameId(id)) {
          setLocal(() => error = 'Le code fait 10 caractères, par exemple 7KQ2M-XH9WD.');
          return;
        }
        setLocal(() {
          busy = true;
          error = null;
        });
        try {
          var server = serverCtrl.text;
          if (showServer) {
            server = await TeleInkApi.findServer(server) ??
                (throw ApiException('Aucun serveur TeleInk à cette adresse.'));
          }
          await app.addFrame(id, server);
          if (dialog.mounted) Navigator.of(dialog).pop(id);
        } on ApiException catch (e) {
          setLocal(() {
            busy = false;
            error = e.message;
          });
        }
      }

      return AlertDialog(
        title: const Text('Rejoindre un cadre'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: idCtrl,
            autofocus: initialId == null,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(labelText: 'Code du cadre', hintText: '7KQ2M-XH9WD', errorText: error),
            onSubmitted: (_) => submit(),
          ),
          if (showServer) ...[
            const SizedBox(height: 12),
            TextField(
              controller: serverCtrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'Adresse du serveur'),
            ),
          ] else
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setLocal(() => showServer = true),
                child: const Text('Autre serveur…'),
              ),
            ),
        ]),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.of(dialog).pop(), child: const Text('Annuler')),
          FilledButton(
            onPressed: busy ? null : submit,
            child: busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Ajouter'),
          ),
        ],
      );
    }),
  );
  if (added != null && context.mounted) {
    showMessage(context, 'Cadre ajouté');
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FramePage(frameId: added)));
  }
}
