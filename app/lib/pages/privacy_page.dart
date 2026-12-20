import 'package:flutter/material.dart';

/// Politique de confidentialité, dans l'appli (Google Play l'exige dans l'appli
/// en plus du lien de la fiche). Même texte que docs/store/confidentialite.html :
/// garder les deux en accord.
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key});

  static const updated = '16 décembre 2026';

  static const sections = <(String, List<String>)>[
    ('En bref', [
      'TeleInk sert à envoyer des photos sur un cadre photo à encre électronique installé chez un proche.',
      'Pas de compte, pas de publicité, pas de statistiques ni de traceurs. Aucune donnée n’est vendue.',
      'Les photos vont du téléphone au serveur TeleInk du cadre, puis au cadre. Seules les personnes '
          'qui ont ajouté ce cadre dans leur appli les voient.',
    ]),
    ('Qui est responsable', [
      'L’appli est publiée par un particulier, qui administre aussi le serveur TeleInk familial. '
          'Son nom et son adresse de contact figurent sur la fiche de l’appli (Google Play, App Store).',
      'Un cadre peut utiliser un autre serveur TeleInk (celui d’un proche, ou le vôtre) : c’est alors la '
          'personne qui l’administre qui est responsable des données qui y sont conservées.',
    ]),
    ('Ce que l’appli envoie au serveur du cadre', [
      'Les photos que vous choisissez d’envoyer, préparées sur le téléphone (recadrage, adaptation aux '
          'six encres du cadre), en deux versions pour le cadre et une petite vignette.',
      'Votre prénom, si vous le renseignez, et le petit mot facultatif qui accompagne une photo.',
      'Un identifiant aléatoire créé à l’installation de l’appli : il sert à savoir quelles photos sont '
          'les vôtres et si vous êtes propriétaire d’un cadre. Le serveur n’en garde qu’une empreinte.',
      'Pour le propriétaire d’un cadre : ses réglages (nom du cadre, fuseau horaire, heure de la photo '
          'du jour, lieu de la météo et ses coordonnées).',
      'Le cadre envoie de son côté son état : batterie, force du signal WiFi, heures de connexion.',
      'Si vous signalez une photo : la raison choisie et la précision facultative. L’expéditeur ne sait pas '
          'qui l’a signalée.',
    ]),
    ('Ce qui ne passe pas par le serveur', [
      'Le nom et le mot de passe du WiFi vont directement du téléphone au cadre, par Bluetooth, pendant '
          'la configuration. Ils ne sont jamais envoyés au serveur.',
      'Le Bluetooth ne sert qu’à configurer un cadre à proximité.',
      'La position du téléphone n’est demandée que si vous choisissez « Position du téléphone » pour la '
          'météo : elle est arrondie à environ 1 km, lue une seule fois et jamais suivie.',
      'L’appli n’accède qu’aux photos que vous choisissez ou que vous partagez vers elle.',
    ]),
    ('Services tiers', [
      'Open-Meteo (open-meteo.com) : quand vous cherchez un lieu pour la météo, le texte tapé lui est '
          'envoyé ; le cadre lui demande chaque jour les prévisions pour les coordonnées du lieu choisi. '
          'Rien d’autre ne lui est transmis.',
      'Le serveur familial est hébergé en France, chez Free (pages perso).',
    ]),
    ('Qui voit vos photos', [
      'Les personnes qui ont ajouté le cadre dans leur appli (propriétaire et invités) voient les '
          'vignettes, les petits mots et les prénoms des photos de ce cadre.',
      'L’administrateur du serveur peut techniquement accéder aux fichiers ; il ne les consulte pas et '
          'ne les transmet à personne, sauf une photo signalée, qu’il examine pour décider de la retirer.',
    ]),
    ('Durée de conservation', [
      'Une photo reste sur le serveur jusqu’à ce que son expéditeur ou le propriétaire du cadre la retire, '
          'ou jusqu’à ce qu’elle sorte du carrousel : les plus anciennes laissent la place aux nouvelles.',
      'Remise à zéro du cadre (bouton maintenu 10 secondes) : tout ce qui concerne ce cadre est effacé '
          'du serveur.',
      'Contre les abus, le serveur garde au plus 24 heures une empreinte non réversible de l’adresse IP, '
          'jamais l’adresse elle-même.',
      'Les signalements sont gardés pour mémoire (les 500 derniers au plus). Quand le propriétaire bloque un '
          'expéditeur, le serveur garde l’empreinte de son appli et son prénom jusqu’au déblocage ou à la remise '
          'à zéro du cadre.',
    ]),
    ('Sécurité', [
      'Toutes les liaisons sont chiffrées (HTTPS). Les clés sont conservées sous forme d’empreintes. Les '
          'mises à jour du cadre sont signées.',
    ]),
    ('Vos droits', [
      'Vous pouvez retirer vos photos à tout moment depuis l’appli ; le propriétaire peut retirer toutes '
          'celles de son cadre, ou remettre le cadre à zéro.',
      'Pour toute autre demande (accès, rectification, effacement, opposition), écrivez à l’adresse de '
          'contact de la fiche de l’appli. Vous pouvez aussi vous adresser à la CNIL (cnil.fr).',
    ]),
    ('Enfants', [
      'L’appli s’adresse aux adultes. Elle n’est pas destinée aux enfants de moins de 15 ans.',
    ]),
  ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Confidentialité')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Text('Mise à jour : $updated', style: t.bodySmall),
            for (final (title, paragraphs) in sections) ...[
              const SizedBox(height: 20),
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
