// Modèles de données échangés avec le serveur TeleInk.

int _int(Object? v, [int def = 0]) => v is num ? v.toInt() : def;
int? _intOrNull(Object? v) => v is num ? v.toInt() : null;
double? _doubleOrNull(Object? v) => v is num ? v.toDouble() : null;
String _str(Object? v, [String def = '']) => v is String ? v : def;
bool _bool(Object? v) => v == true;

/// Cadre enregistré sur ce téléphone (identifiant + serveur qui l'héberge).
class FrameRef {
  FrameRef({required this.id, required this.server, this.name = ''});

  final String id;
  final String server;
  String name;

  Map<String, dynamic> toJson() => {'id': id, 'server': server, 'name': name};

  factory FrameRef.fromJson(Map<String, dynamic> j) =>
      FrameRef(id: _str(j['id']), server: _str(j['server']), name: _str(j['name']));
}

class FrameSettings {
  FrameSettings({
    required this.name,
    required this.rotation,
    required this.refreshTime,
    required this.timezone,
    required this.carousel,
    required this.carouselOrder,
    required this.carouselEvery,
    required this.batteryIcon,
    required this.ota,
    required this.showDate,
    required this.showCaption,
    required this.weather,
    this.weatherLat,
    this.weatherLon,
    required this.weatherPlace,
  });

  String name;
  int rotation; // 0, 90, 180, 270
  String refreshTime; // "HH:MM" : photo du jour et synchronisation quotidienne
  String timezone; // IANA, ex. Europe/Paris
  bool carousel; // le cadre fait tourner lui-même ses photos
  String carouselOrder; // sequential | random
  int carouselEvery; // minutes entre deux photos du carrousel
  String batteryIcon; // low | always | never
  bool ota;
  // Bandeau blanc en bas de l'écran
  bool showDate;
  bool showCaption; // message envoyé avec la photo
  bool weather;
  double? weatherLat;
  double? weatherLon;
  String weatherPlace;

  bool get landscape => rotation == 90 || rotation == 270;
  bool get hasWeatherPlace => weatherLat != null && weatherLon != null;

  /// Le cadre affichera un bandeau en bas (pour une photo avec ou sans message).
  bool bandFor({required bool withCaption}) => showDate || weather || (withCaption && showCaption);

  factory FrameSettings.fromJson(Map<String, dynamic> j) => FrameSettings(
        name: _str(j['name'], 'Mon cadre'),
        rotation: _int(j['rotation']),
        refreshTime: _str(j['refresh_time'], '07:00'),
        timezone: _str(j['timezone'], 'Europe/Paris'),
        carousel: j['carousel'] != false,
        carouselOrder: _str(j['carousel_order'], 'sequential'),
        carouselEvery: _int(j['carousel_every'], 1440),
        batteryIcon: _str(j['battery_icon'], 'low'),
        ota: j['ota'] != false,
        showDate: _bool(j['show_date']),
        showCaption: j['show_caption'] != false,
        weather: _bool(j['weather']),
        weatherLat: _doubleOrNull(j['weather_lat']),
        weatherLon: _doubleOrNull(j['weather_lon']),
        weatherPlace: _str(j['weather_place']),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'rotation': rotation,
        'refresh_time': refreshTime,
        'timezone': timezone,
        'carousel': carousel,
        'carousel_order': carouselOrder,
        'carousel_every': carouselEvery,
        'battery_icon': batteryIcon,
        'ota': ota,
        'show_date': showDate,
        'show_caption': showCaption,
        'weather': weather,
        'weather_lat': weatherLat,
        'weather_lon': weatherLon,
        'weather_place': weatherPlace,
      };

  FrameSettings copy() => FrameSettings.fromJson(toJson());
}

/// Mémoire des photos du cadre : flash interne (~90 photos) ou carte microSD.
class FrameStorage {
  FrameStorage({required this.medium, required this.sd, required this.count, required this.totalMb, required this.usedMb});

  final String medium; // flash | sd
  final String sd; // none | ok | unreadable
  final int count;
  final int totalMb;
  final int usedMb;

  bool get onSd => medium == 'sd';
  bool get sdUnreadable => sd == 'unreadable';

  factory FrameStorage.fromJson(Map<String, dynamic> j) => FrameStorage(
        medium: _str(j['medium'], 'flash'),
        sd: _str(j['sd'], 'none'),
        count: _int(j['count']),
        totalMb: _int(j['total_mb']),
        usedMb: _int(j['used_mb']),
      );
}

class FrameStatus {
  FrameStatus({
    required this.lastSyncAt,
    required this.nextWakeAt,
    required this.nextDailyAt,
    this.batteryMv,
    this.batteryPct,
    required this.plugged,
    required this.charging,
    this.rssi,
    required this.fails,
    required this.lastReason,
    required this.storage,
    required this.sdFormatPending,
  });

  final int lastSyncAt;
  final int nextWakeAt;
  final int nextDailyAt;
  final int? batteryMv;
  final int? batteryPct;
  final bool plugged;
  final bool charging;
  final int? rssi;
  final int fails;
  final String lastReason;
  final FrameStorage storage;
  final bool sdFormatPending;

  bool get neverSeen => lastSyncAt == 0;

  factory FrameStatus.fromJson(Map<String, dynamic> j) => FrameStatus(
        lastSyncAt: _int(j['last_sync_at']),
        nextWakeAt: _int(j['next_wake_at']),
        nextDailyAt: _int(j['next_daily_at']),
        batteryMv: _intOrNull(j['battery_mv']),
        batteryPct: _intOrNull(j['battery_pct']),
        plugged: _bool(j['plugged']),
        charging: _bool(j['charging']),
        rssi: _intOrNull(j['rssi']),
        fails: _int(j['fails']),
        lastReason: _str(j['last_reason']),
        storage: FrameStorage.fromJson(Map<String, dynamic>.from(j['storage'] as Map? ?? const {})),
        sdFormatPending: _bool(j['sd_format_pending']),
      );
}

class FrameImage {
  FrameImage({
    required this.id,
    required this.createdAt,
    required this.sender,
    required this.mine,
    required this.shownCount,
    required this.lastShownAt,
    required this.queued,
    required this.queuePosition,
    this.showAt,
    required this.inCarousel,
    required this.thumbUrl,
    required this.caption,
    this.reports = 0,
    this.reportedByMe = false,
    this.canBlock = false,
    this.carouselNumber,
  });

  final String id;

  /// N° dans le carrousel (1 = la plus ancienne), null hors carrousel.
  final int? carouselNumber;
  final int createdAt;
  final String sender;

  /// Nombre de signalements (connu du propriétaire seulement).
  final int reports;

  /// Ce téléphone a signalé la photo.
  final bool reportedByMe;

  /// Le propriétaire peut bloquer l'expéditeur de cette photo.
  final bool canBlock;

  /// Envoyée depuis ce téléphone (on peut alors la retirer, même en invité).
  final bool mine;
  final int shownCount;
  final int lastShownAt;
  final bool queued;
  final int? queuePosition;

  /// Estimation (serveur) de l'heure d'affichage pour une photo de la pile.
  final int? showAt;
  final bool inCarousel;
  final String thumbUrl;

  /// Message envoyé avec la photo (affiché dans le bandeau du cadre).
  final String caption;

  factory FrameImage.fromJson(Map<String, dynamic> j) => FrameImage(
        id: _str(j['id']),
        createdAt: _int(j['created_at']),
        sender: _str(j['sender']),
        mine: _bool(j['mine']),
        shownCount: _int(j['shown_count']),
        lastShownAt: _int(j['last_shown_at']),
        queued: _bool(j['queued']),
        queuePosition: _intOrNull(j['queue_position']),
        showAt: _intOrNull(j['show_at']),
        inCarousel: _bool(j['in_carousel']),
        thumbUrl: _str(j['thumb_url']),
        caption: _str(j['caption']),
        reports: _int(j['reports']),
        reportedByMe: _bool(j['reported_by_me']),
        canBlock: _bool(j['can_block']),
        carouselNumber: _intOrNull(j['carousel_number']),
      );
}

/// Expéditeur bloqué par le propriétaire d'un cadre.
class BlockedSender {
  BlockedSender({required this.id, required this.name, required this.time});

  final String id;
  final String name;
  final int time;

  factory BlockedSender.fromJson(Map<String, dynamic> j) =>
      BlockedSender(id: _str(j['id']), name: _str(j['name']), time: _int(j['t']));
}

class HistoryEntry {
  HistoryEntry({required this.time, required this.reason, required this.shown, this.batteryPct, required this.charging});

  final int time;
  final String reason;
  final String shown;
  final int? batteryPct;
  final bool charging;

  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        time: _int(j['t']),
        reason: _str(j['r']),
        shown: _str(j['show']),
        batteryPct: _intOrNull(j['pct']),
        charging: _bool(j['chg']),
      );
}

/// Couleurs réellement perçues sur le panneau, dans l'ordre des codes Spectra 6
/// utilisés pour le tramage : noir, blanc, jaune, rouge, bleu, vert.
class PanelPalette {
  const PanelPalette(this.rgb);

  final List<List<int>> rgb;

  static const names = ['black', 'white', 'yellow', 'red', 'blue', 'green'];

  /// Codes 4 bits envoyés au panneau pour chaque couleur ci-dessus.
  static const codes = [0x0, 0x1, 0x2, 0x3, 0x5, 0x6];

  static const spectra6 = PanelPalette([
    [2, 2, 2],
    [190, 200, 200],
    [205, 202, 0],
    [135, 19, 0],
    [5, 64, 158],
    [39, 102, 60],
  ]);

  factory PanelPalette.fromJson(Object? j) {
    if (j is! Map) return spectra6;
    final out = <List<int>>[];
    for (var i = 0; i < names.length; i++) {
      final v = j[names[i]];
      if (v is List && v.length == 3 && v.every((e) => e is num)) {
        out.add(v.map((e) => (e as num).toInt().clamp(0, 255)).toList());
      } else {
        out.add(spectra6.rgb[i]);
      }
    }
    return PanelPalette(out);
  }
}

class FrameInfo {
  FrameInfo({
    required this.id,
    required this.server,
    required this.model,
    required this.width,
    required this.height,
    required this.fw,
    required this.isOwner,
    required this.hasOwner,
    required this.settings,
    required this.carouselMax,
    this.maxPhotoBytes = 700 * 1024,
    this.maxThumbBytes = 250 * 1024,
    required this.palette,
    required this.joinUrl,
    required this.current,
    required this.queue,
    required this.carousel,
    required this.images,
    required this.status,
    required this.history,
    this.blocked = const [],
    this.canShow = false,
    this.showRequest,
  });

  /// Le cadre sait afficher une photo demandée (firmware 1.3.0 et plus).
  final bool canShow;

  /// Photo demandée (« Afficher sur le cadre ») pas encore affichée.
  final String? showRequest;

  final String id;
  final String server;
  final String model;
  final int width; // largeur native du panneau (1200)
  final int height; // hauteur native (1600)
  final String fw;

  /// Ce téléphone a configuré le cadre : il règle le cadre et gère le carrousel.
  final bool isOwner;
  final bool hasOwner;
  final FrameSettings settings;
  final int carouselMax;

  /// Tailles maximales acceptées par le serveur : chaque version tramée, la vignette.
  final int maxPhotoBytes;
  final int maxThumbBytes;
  final PanelPalette palette;
  final String joinUrl;
  final String? current;
  final List<String> queue;
  final List<String> carousel;
  final List<FrameImage> images;
  final FrameStatus status;
  final List<HistoryEntry> history;

  FrameImage? imageById(String? id) {
    if (id == null) return null;
    for (final i in images) {
      if (i.id == id) return i;
    }
    return null;
  }

  FrameImage? get currentImage => imageById(current);

  List<FrameImage> get queuedImages => [
        for (final id in queue)
          if (imageById(id) != null) imageById(id)!,
      ];

  List<FrameImage> get carouselImages => [
        for (final id in carousel)
          if (imageById(id) != null) imageById(id)!,
      ];

  /// Expéditeurs bloqués (liste remplie pour le propriétaire seulement).
  final List<BlockedSender> blocked;

  /// Peut retirer cette photo : le propriétaire, ou la personne qui l'a envoyée.
  bool canDelete(FrameImage img) => isOwner || img.mine;

  /// Peut modifier le message de la photo, ou la faire afficher : mêmes droits.
  bool canEdit(FrameImage img) => isOwner || img.mine;

  /// Dimensions vues par la personne qui regarde le cadre (selon l'orientation).
  int get viewWidth => settings.landscape ? height : width;
  int get viewHeight => settings.landscape ? width : height;

  factory FrameInfo.fromJson(String server, Map<String, dynamic> j) {
    final images = (j['images'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => FrameImage.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return FrameInfo(
      id: _str(j['id']),
      server: server,
      model: _str(j['model'], 'e1004'),
      width: _int(j['width'], 1200),
      height: _int(j['height'], 1600),
      fw: _str(j['fw']),
      isOwner: _bool(j['is_owner']),
      hasOwner: _bool(j['has_owner']),
      settings: FrameSettings.fromJson(Map<String, dynamic>.from(j['settings'] as Map? ?? const {})),
      carouselMax: _int(j['carousel_max'], 80),
      maxPhotoBytes: _int((j['upload_limits'] as Map?)?['photo'], 700 * 1024),
      maxThumbBytes: _int((j['upload_limits'] as Map?)?['thumb'], 250 * 1024),
      palette: PanelPalette.fromJson(j['palette']),
      joinUrl: _str(j['join_url']),
      current: j['current'] is String ? j['current'] as String : null,
      queue: (j['queue'] as List? ?? const []).whereType<String>().toList(),
      carousel: (j['carousel'] as List? ?? const []).whereType<String>().toList(),
      images: images,
      status: FrameStatus.fromJson(Map<String, dynamic>.from(j['status'] as Map? ?? const {})),
      history: (j['history'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => HistoryEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      blocked: (j['blocked'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => BlockedSender.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      canShow: _bool(j['can_show']),
      showRequest: (j['show_request'] as Map?)?['id'] is String ? (j['show_request'] as Map)['id'] as String : null,
    );
  }
}
