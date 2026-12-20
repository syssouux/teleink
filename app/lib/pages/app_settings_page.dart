import 'package:flutter/material.dart';

import '../services/api.dart';
import '../services/app_state.dart';
import '../widgets/common.dart';
import 'privacy_page.dart';
import 'terms_page.dart';

/// Réglages de l'appli (sur ce téléphone uniquement).
class AppSettingsPage extends StatefulWidget {
  const AppSettingsPage({super.key});

  @override
  State<AppSettingsPage> createState() => _AppSettingsPageState();
}

class _AppSettingsPageState extends State<AppSettingsPage> {
  late final TextEditingController _sender = TextEditingController(text: app.senderName);
  late final TextEditingController _server = TextEditingController(text: app.defaultServer);
  bool? _serverOk;
  bool _testing = false;

  @override
  void dispose() {
    _sender.dispose();
    _server.dispose();
    super.dispose();
  }

  Future<void> _testServer() async {
    setState(() {
      _testing = true;
      _serverOk = null;
    });
    final found = await TeleInkApi.findServer(_server.text);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _serverOk = found != null;
      if (found != null) _server.text = found;
    });
    if (found != null) await app.setPreferences(server: found);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Réglages')),
      body: ListenableBuilder(
        listenable: app,
        builder: (context, _) => ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 40), children: [
          const SectionTitle('Votre prénom'),
          TextField(
            controller: _sender,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              hintText: 'ex. Léa',
              helperText: 'Indiqué avec chaque photo envoyée, visible par les autres membres.',
            ),
            onChanged: (v) => app.setPreferences(sender: v),
          ),

          const SectionTitle('Serveur'),
          TextField(
            controller: _server,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'Adresse du serveur TeleInk',
              hintText: 'ex. https://exemple.fr/teleink',
              helperText: 'Remplie toute seule par un cadre ou un lien d’invitation. '
                  'Chaque cadre garde son propre serveur.',
              helperMaxLines: 3,
              suffixIcon: _testing
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : (_serverOk == null
                      ? null
                      : Icon(_serverOk! ? Icons.check_circle_rounded : Icons.error_rounded,
                          color: _serverOk! ? Colors.green : Theme.of(context).colorScheme.error)),
            ),
            onSubmitted: (_) => _testServer(),
          ),
          const SizedBox(height: 8),
          Row(children: [
            OutlinedButton(onPressed: _testing ? null : _testServer, child: const Text('Tester et enregistrer')),
          ]),
          if (_serverOk == false)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Aucun serveur TeleInk à cette adresse.',
                  style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error)),
            ),

          const SectionTitle('À propos'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.info_outline_rounded),
            title: const Text('TeleInk'),
            subtitle: const Text('Cadre photo familial e-ink · Seeed reTerminal E1004 (Spectra 6, 13,3"). '
                'Les couleurs sont optimisées automatiquement pour l’encre électronique.'),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'TeleInk',
              applicationLegalese: 'Tramage inspiré de aitjcize/esp32-photoframe (MIT). '
                  'Météo : Open-Meteo.com (données CC BY 4.0).',
            ),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.privacy_tip_outlined),
            title: const Text('Confidentialité'),
            subtitle: const Text('Ce que l’appli envoie, à qui, et combien de temps c’est gardé.'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PrivacyPage())),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.gavel_rounded),
            title: const Text('Conditions d’utilisation'),
            subtitle: const Text('Ce qu’on peut envoyer, et comment les photos sont modérées.'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TermsPage())),
          ),
        ]),
      ),
    );
  }
}
