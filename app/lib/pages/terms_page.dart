import 'package:flutter/material.dart';

import '../services/app_state.dart';

/// Conditions d'utilisation, acceptées une fois avant le premier envoi de photo
/// (Google Play l'exige des applis où les utilisateurs partagent du contenu).
/// Changer le texte de façon importante : augmenter AppState.termsVersion pour
/// les faire accepter de nouveau.
class TermsPage extends StatelessWidget {
  const TermsPage({super.key});

  static const sections = <(String, List<String>)>[
    ('À quoi sert TeleInk', [
      'TeleInk sert à envoyer des photos, avec un petit mot si vous le souhaitez, sur le cadre photo '
          'd’un proche. Seules les personnes qui ont ajouté ce cadre dans leur appli voient ses photos.',
    ]),
    ('Ce que vous pouvez envoyer', [
      'Des photos adaptées à un cadre de famille. Vous êtes responsable de ce que vous envoyez.',
      'Sont interdits : les contenus illégaux ; la nudité et les contenus sexuels ; la violence, la haine, '
          'le harcèlement et les menaces ; tout contenu qui met en danger des enfants (tolérance zéro, '
          'signalé aux autorités) ; les photos de personnes qui ne seraient pas d’accord ; la publicité.',
    ]),
    ('Modération', [
      'Le propriétaire d’un cadre peut retirer n’importe quelle photo et bloquer un expéditeur : '
          'celui-ci perd alors l’accès au cadre.',
      'Chacun peut signaler une photo depuis l’appli. L’administrateur du serveur examine les '
          'signalements, retire les contenus contraires à ces règles et peut retirer l’accès à un cadre.',
    ]),
    ('Service', [
      'TeleInk est fourni gracieusement, sans garantie : le serveur peut être indisponible et les photos '
          'peuvent être retirées (carrousel plein, remise à zéro du cadre). Gardez vos originaux.',
      'Vos données sont traitées comme l’explique la page Confidentialité (Réglages de l’appli).',
      'Ces conditions peuvent évoluer : l’appli vous demandera alors d’accepter la nouvelle version.',
    ]),
  ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Conditions d’utilisation')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            for (final (title, paragraphs) in sections) ...[
              const SizedBox(height: 16),
              Text(title, style: t.titleMedium),
              for (final p in paragraphs)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(p, style: t.bodyMedium),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Avant un envoi : fait accepter les conditions si ce n'est pas déjà fait.
/// Retourne true si l'envoi peut continuer.
Future<bool> ensureTermsAccepted(BuildContext context) async {
  if (!app.needsTerms) return true;
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Avant votre premier envoi'),
      content: const Text(
        'Envoyez seulement des photos adaptées à un cadre de famille : rien d’illégal, de sexuel, '
        'de violent ou de blessant, et pas de photos de personnes qui ne seraient pas d’accord.\n\n'
        'Le propriétaire du cadre peut retirer vos photos ou vous bloquer, et chacun peut signaler une photo.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(d).push(MaterialPageRoute<void>(builder: (_) => const TermsPage())),
          child: const Text('Lire les conditions'),
        ),
        TextButton(onPressed: () => Navigator.of(d).pop(false), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.of(d).pop(true), child: const Text('J’accepte')),
      ],
    ),
  );
  if (ok != true) return false;
  await app.acceptTerms();
  return true;
}
