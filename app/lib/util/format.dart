// Mise en forme (français) : dates relatives, identifiants, fuseaux horaires.

const _weekdays = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
const _months = [
  'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
  'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
];

String _two(int v) => v.toString().padLeft(2, '0');

String hhmm(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

DateTime fromUnix(int s) => DateTime.fromMillisecondsSinceEpoch(s * 1000);

/// "à l'instant", "il y a 5 min", "il y a 3 h", "hier à 18:02", "le 12 mars"
String agoFr(int unix) {
  if (unix <= 0) return 'jamais';
  final d = fromUnix(unix);
  final now = DateTime.now();
  final diff = now.difference(d);
  if (diff.inSeconds < 60) return "à l'instant";
  if (diff.inMinutes < 60) return 'il y a ${diff.inMinutes} min';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final days = today.difference(day).inDays;
  if (days == 0) return 'il y a ${diff.inHours} h';
  if (days == 1) return 'hier à ${hhmm(d)}';
  if (days < 7) return '${_weekdays[d.weekday - 1]} à ${hhmm(d)}';
  return 'le ${d.day} ${_months[d.month - 1]}';
}

/// "aujourd'hui à 07:00", "demain à 07:00", "jeudi à 07:00"
String whenFr(int unix) {
  if (unix <= 0) return 'bientôt';
  final d = fromUnix(unix);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final days = day.difference(today).inDays;
  if (days <= 0) return "aujourd'hui à ${hhmm(d)}";
  if (days == 1) return 'demain à ${hhmm(d)}';
  if (days < 7) return '${_weekdays[d.weekday - 1]} à ${hhmm(d)}';
  return 'le ${d.day} ${_months[d.month - 1]}';
}

String dateFr(int unix) {
  final d = fromUnix(unix);
  return '${d.day} ${_months[d.month - 1]} ${d.year} à ${hhmm(d)}';
}

/// "7KQ2MXH9WD" -> "7KQ2M-XH9WD"
String formatFrameId(String id) => id.length == 10 ? '${id.substring(0, 5)}-${id.substring(5)}' : id;

/// Nettoie un code saisi : majuscules, sans tiret ni espace, O->0 et I/L->1.
String normalizeFrameId(String raw) {
  final s = raw.toUpperCase().replaceAll(RegExp(r'[^0-9A-Z]'), '');
  return s.replaceAll('O', '0').replaceAll('I', '1').replaceAll('L', '1');
}

bool isValidFrameId(String id) => RegExp(r'^[0-9A-HJKMNP-TV-Z]{10}$').hasMatch(id);

/// Intervalles proposés pour le carrousel (minutes -> libellé), comme le serveur.
/// Chaque changement est un rafraîchissement complet de l'écran : 6 h au moins.
const carouselEveryOptions = <int, String>{
  360: 'Toutes les 6 heures',
  720: 'Deux fois par jour',
  1440: 'Chaque jour',
  2880: 'Tous les 2 jours',
  10080: 'Chaque semaine',
};

/// "toutes les 6 heures", "chaque jour"… (en minuscules, pour une phrase)
String everyFr(int minutes) {
  final l = carouselEveryOptions[minutes];
  if (l != null) return l[0].toLowerCase() + l.substring(1);
  if (minutes % 1440 == 0) return 'tous les ${minutes ~/ 1440} jours';
  if (minutes % 60 == 0) return 'toutes les ${minutes ~/ 60} heures';
  return 'toutes les $minutes minutes';
}

/// Fuseaux proposés (IANA -> libellé)
const timezones = <String, String>{
  'Europe/Paris': 'France (Paris)',
  'Europe/Brussels': 'Belgique (Bruxelles)',
  'Europe/Zurich': 'Suisse (Zurich)',
  'Europe/Luxembourg': 'Luxembourg',
  'Europe/Monaco': 'Monaco',
  'Europe/London': 'Royaume-Uni (Londres)',
  'Europe/Lisbon': 'Portugal (Lisbonne)',
  'Europe/Madrid': 'Espagne (Madrid)',
  'Europe/Rome': 'Italie (Rome)',
  'Europe/Berlin': 'Allemagne (Berlin)',
  'Europe/Amsterdam': 'Pays-Bas (Amsterdam)',
  'Europe/Athens': 'Grèce (Athènes)',
  'Africa/Casablanca': 'Maroc (Casablanca)',
  'Africa/Algiers': 'Algérie (Alger)',
  'Africa/Tunis': 'Tunisie (Tunis)',
  'Africa/Dakar': 'Sénégal (Dakar)',
  'Africa/Abidjan': "Côte d'Ivoire (Abidjan)",
  'Indian/Reunion': 'La Réunion',
  'America/Guadeloupe': 'Guadeloupe',
  'America/Martinique': 'Martinique',
  'America/Cayenne': 'Guyane',
  'Pacific/Noumea': 'Nouvelle-Calédonie',
  'Pacific/Tahiti': 'Polynésie (Tahiti)',
  'America/Montreal': 'Québec (Montréal)',
  'America/New_York': 'États-Unis (New York)',
  'America/Los_Angeles': 'États-Unis (Los Angeles)',
  'Asia/Tokyo': 'Japon (Tokyo)',
  'Australia/Sydney': 'Australie (Sydney)',
};

/// Devine un fuseau à partir du nom et du décalage horaire du téléphone.
String guessTimezone() {
  final now = DateTime.now();
  final name = now.timeZoneName.toUpperCase();
  final offset = now.timeZoneOffset.inMinutes;
  if (const {'CET', 'CEST', 'MET', 'MEST'}.contains(name)) return 'Europe/Paris';
  if (const {'GMT', 'BST', 'WET', 'WEST'}.contains(name)) return 'Europe/London';
  switch (offset) {
    case 60:
    case 120:
      return 'Europe/Paris';
    case 0:
      return 'Europe/London';
    case 240:
      return 'Indian/Reunion';
    case -240:
      return now.month >= 4 && now.month <= 10 ? 'America/New_York' : 'America/Guadeloupe';
    case -300:
      return 'America/New_York';
    case 660:
      return 'Pacific/Noumea';
    case -600:
      return 'Pacific/Tahiti';
    default:
      return 'Europe/Paris';
  }
}

/// "812 Mo", "4,1 Go"
String sizeFr(int mb) {
  if (mb < 1000) return '$mb Mo';
  final go = mb / 1024;
  return '${go.toStringAsFixed(go < 10 ? 1 : 0).replaceAll('.', ',')} Go';
}
