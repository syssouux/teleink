<?php
// api.php — point d'entrée unique de l'API TeleInk (cadres et appli).
// Toutes les actions passent par ?a=<action>. Voir README.md pour le détail.

define('TELEINK', 1);
require __DIR__ . '/lib/common.php';
require __DIR__ . '/lib/store.php';
require __DIR__ . '/lib/logic.php';
require __DIR__ . '/lib/ratelimit.php';
require __DIR__ . '/lib/reports.php';

set_exception_handler(function ($e) {
    error_log('TeleInk: ' . $e->getMessage());
    tk_error('Erreur interne du serveur', 500, 'internal');
});

$action = $_GET['a'] ?? '';
$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';

switch ($action) {
    case 'ping':
        $lim = tk_upload_limits();
        tk_json_out(['ok' => true, 'service' => 'teleink', 'version' => TK_SERVER_VERSION, 'time' => tk_now(),
            'upload_limits' => ['photo' => $lim['photo'], 'thumb' => $lim['thumb']]]);
        break;
    case 'device_register':
        require_post($method);
        device_register();
        break;
    case 'device_sync':
        require_post($method);
        device_sync();
        break;
    case 'device_ack':
        require_post($method);
        device_ack();
        break;
    case 'device_image':
        device_image();
        break;
    case 'device_reset':
        require_post($method);
        device_reset();
        break;
    case 'device_firmware':
        device_firmware();
        break;
    case 'screen':
        app_screen();
        break;
    case 'screen_update':
        require_post($method);
        app_screen_update();
        break;
    case 'upload':
        require_post($method);
        app_upload();
        break;
    case 'image_delete':
        require_post($method);
        app_image_delete();
        break;
    case 'image_show':
        require_post($method);
        app_image_show();
        break;
    case 'image_caption':
        require_post($method);
        app_image_caption();
        break;
    case 'thumb':
        app_image_file('_t.jpg');
        break;
    case 'image_report':
        require_post($method);
        app_image_report();
        break;
    case 'sender_block':
        require_post($method);
        app_sender_block();
        break;
    case 'sender_unblock':
        require_post($method);
        app_sender_unblock();
        break;
    default:
        tk_error('Action inconnue', 404, 'unknown_action');
}

// ---------------------------------------------------------------------------

function require_post(string $method): void
{
    if ($method !== 'POST') {
        tk_error('Méthode POST attendue', 405, 'method');
    }
}

/** Identifiants envoyés par le cadre (en-têtes, sinon corps JSON, sinon URL). */
function device_credentials(): array
{
    $body = tk_json_in();
    $id = tk_header('X-TeleInk-Id') ?: ($body['id'] ?? ($_GET['id'] ?? ''));
    $key = tk_header('X-TeleInk-Key') ?: ($body['key'] ?? ($_GET['k'] ?? ''));
    return [tk_normalize_id($id), strtolower((string)$key)];
}

/** Ouvre le cadre du cadre authentifié (verrouillé). */
function device_open(): array
{
    [$id, $key] = device_credentials();
    if (!tk_valid_screen_id($id) || !preg_match('/^[0-9a-f]{32}$/', $key)) {
        tk_error('Identifiants du cadre invalides', 401, 'auth');
    }
    $store = new TkScreenStore($id);
    if (!$store->exists()) {
        tk_error('Cadre inconnu', 401, 'unknown_screen');
    }
    $store->lock();
    $screen = $store->load();
    if (!$screen || !hash_equals($screen['key_hash'], hash('sha256', $key))) {
        $store->unlock();
        tk_error('Clé du cadre refusée', 403, 'auth');
    }
    return [$store, $screen];
}

function device_register(): void
{
    $b = tk_json_in();
    $id = tk_normalize_id($b['id'] ?? '');
    $key = strtolower((string)($b['key'] ?? ''));
    if (!tk_valid_screen_id($id) || !preg_match('/^[0-9a-f]{32}$/', $key)) {
        tk_error('Identifiants invalides', 400, 'bad_request');
    }
    $hash = hash('sha256', $key);
    $store = new TkScreenStore($id);
    if (!$store->exists()) {
        // Serveur familial : seuls les cadres qui connaissent le code s'inscrivent
        $code = (string)(tk_config()['register_code'] ?? '');
        if ($code !== '' && !hash_equals($code, (string)($b['code'] ?? ''))) {
            tk_error("Serveur privé : ce cadre n'a pas le code d'inscription", 403, 'register_closed');
        }
        // Nouveau cadre : quelques-uns par jour et par connexion au plus
        tk_rate_take('new_frames', 'nouveaux cadres');
    }
    $store->lock();
    $screen = $store->load();
    if ($screen) {
        if (!hash_equals($screen['key_hash'], $hash)) {
            $store->unlock();
            tk_error('Cet identifiant appartient déjà à un autre cadre', 409, 'conflict');
        }
    } else {
        $screen = tk_default_screen($id, $hash, [
            'model' => tk_safe_text($b['model'] ?? 'e1004', 20),
            'w' => (int)($b['w'] ?? 1200),
            'h' => (int)($b['h'] ?? 1600),
            'fw' => tk_safe_text($b['fw'] ?? '', 20),
            'fw_code' => (int)($b['fw_code'] ?? 0),
        ]);
    }
    $screen['fw'] = tk_safe_text($b['fw'] ?? $screen['fw'], 20);
    $screen['fw_code'] = (int)($b['fw_code'] ?? $screen['fw_code']);
    // Le téléphone qui vient de configurer le cadre (à côté de lui, en Bluetooth)
    // en devient propriétaire : il pourra régler le cadre et gérer le carrousel.
    $owner = strtolower((string)($b['owner'] ?? ''));
    if (preg_match('/^[0-9a-f]{32}$/', $owner)) {
        $h = hash('sha256', $owner);
        $owners = array_values(array_filter($screen['owners'] ?? [], function ($o) use ($h) {
            return $o !== $h;
        }));
        array_unshift($owners, $h);
        $screen['owners'] = array_slice($owners, 0, 5);
    }
    $store->save($screen);
    $store->unlock();
    tk_json_out(['ok' => true, 'id' => $id, 'join_url' => tk_join_url($id)]);
}

/**
 * Firmwares proposés : firmware/manifest.php (« <?php return [...]; », illisible
 * depuis le web) ou firmware/manifest.json.
 */
function tk_fw_manifest(): ?array
{
    $dir = __DIR__ . '/firmware';
    if (is_file($dir . '/manifest.php')) {
        $m = include $dir . '/manifest.php';
        return is_array($m) ? $m : null;
    }
    $m = @json_decode((string)@file_get_contents($dir . '/manifest.json'), true);
    return is_array($m) ? $m : null;
}

/** Signature d'un lien de téléchargement du firmware (valable 1 h, pour ce cadre). */
function tk_fw_sig(string $screenId, string $file, int $exp): string
{
    return hash_hmac('sha256', 'fw|' . $screenId . '|' . $file . '|' . $exp, tk_server_secret());
}

/**
 * Mise à jour proposée au cadre. Le fichier n'est jamais servi directement (la
 * version famille contient le code d'inscription) : le lien passe par
 * api.php, signé pour ce cadre et valable une heure.
 */
function ota_offer(array $screen): ?array
{
    if (empty($screen['settings']['ota'])) {
        return null;
    }
    $manifest = tk_fw_manifest();
    $entry = $manifest[$screen['model']] ?? null;
    if (!is_array($entry) || (int)($entry['code'] ?? 0) <= (int)$screen['fw_code']) {
        return null;
    }
    $file = basename((string)($entry['file'] ?? ''));
    if ($file === '' || !is_file(__DIR__ . '/firmware/' . $file)) {
        return null;
    }
    $exp = tk_now() + 3600;
    return ['code' => (int)$entry['code'], 'version' => (string)($entry['version'] ?? ''),
        'url' => tk_base_url() . '/api.php?a=device_firmware&screen=' . $screen['id'] . '&f=' . rawurlencode($file)
            . '&exp=' . $exp . '&sig=' . tk_fw_sig($screen['id'], $file, $exp)];
}

/** Téléchargement du firmware par le cadre (lien signé donné par device_sync). */
function device_firmware(): void
{
    $id = tk_normalize_id($_GET['screen'] ?? '');
    $file = basename((string)($_GET['f'] ?? ''));
    $exp = (int)($_GET['exp'] ?? 0);
    $sig = (string)($_GET['sig'] ?? '');
    if (!tk_valid_screen_id($id) || $file === '' || $exp < tk_now()
        || !hash_equals(tk_fw_sig($id, $file, $exp), $sig)) {
        tk_error('Lien de mise à jour invalide ou expiré', 403, 'forbidden');
    }
    $path = __DIR__ . '/firmware/' . $file;
    if (!is_file($path)) {
        tk_error('Fichier introuvable', 404, 'not_found');
    }
    if (substr($file, -4) !== '.php') {
        send_file($path, 'application/octet-stream', false);
    }
    // « .bin.php » : le binaire précédé de la ligne de garde (inexploitable même
    // si le .htaccess du dossier est ignoré par l'hébergeur)
    $raw = (string)file_get_contents($path);
    if (strpos($raw, TK_GUARD) === 0) {
        $raw = substr($raw, strlen(TK_GUARD));
    }
    header('Content-Type: application/octet-stream');
    header('Content-Length: ' . strlen($raw));
    header('Cache-Control: no-store');
    echo $raw;
    exit;
}

function device_sync(): void
{
    [$store, $screen] = device_open();
    $b = tk_json_in();
    $now = tk_now();
    $reason = in_array($b['reason'] ?? '', ['boot', 'timer', 'button', 'refresh'], true) ? $b['reason'] : 'timer';
    $st = &$screen['state'];
    $st['last_sync_at'] = $now;
    $st['last_reason'] = $reason;
    $st['battery_mv'] = isset($b['mv']) ? (int)$b['mv'] : null;
    $st['battery_pct'] = isset($b['pct']) ? (int)$b['pct'] : null;
    $st['plugged'] = !empty($b['plugged']);
    $st['charging'] = !empty($b['charging']);
    $st['rssi'] = isset($b['rssi']) ? (int)$b['rssi'] : null;
    $st['fails'] = (int)($b['fails'] ?? 0);
    if (isset($b['storage']) && is_array($b['storage'])) {
        $g = $b['storage'];
        $st['storage'] = [
            'medium' => ($g['medium'] ?? '') === 'sd' ? 'sd' : 'flash',
            'sd' => in_array($g['sd'] ?? '', ['none', 'ok', 'unreadable'], true) ? $g['sd'] : 'none',
            'count' => max(0, (int)($g['count'] ?? 0)),
            'total_mb' => max(0, (int)($g['total_mb'] ?? 0)),
            'used_mb' => max(0, (int)($g['used_mb'] ?? 0)),
        ];
    }
    // Formatage de la carte SD effectué : la demande est close
    if (!empty($st['sd_format_req']) && (int)($b['sd_format_done'] ?? 0) === (int)$st['sd_format_req']) {
        $st['sd_format_req'] = 0;
    }
    if (!empty($b['fw'])) {
        $screen['fw'] = tk_safe_text($b['fw'], 20);
        $screen['fw_code'] = (int)($b['fw_code'] ?? $screen['fw_code']);
    }
    unset($st);

    [$res, $removed] = tk_sync($screen, $now, $reason, (string)($b['shown_key'] ?? ''));

    $hist = $screen['history'] ?? [];
    $hist[] = ['t' => $now, 'r' => $reason, 'show' => $screen['state']['current'] ?? 'welcome',
        'pct' => $screen['state']['battery_pct'], 'chg' => $screen['state']['charging']];
    $screen['history'] = array_slice($hist, -30);

    $store->save($screen);
    foreach ($removed as $rid) {
        $store->deleteImageFiles($rid);
    }
    $store->unlock();

    $s = $screen['settings'];
    tk_json_out([
        'ok' => true,
        'now' => $now,
        'next_wake_s' => $res['next_wake_s'],
        'next_daily_s' => $res['next_daily_s'],
        'show' => $res['show'],
        'variant' => $res['variant'],
        'carousel' => $res['carousel'],
        'screen' => [
            'name' => $s['name'],
            'rotation' => (int)$s['rotation'],
            'battery_icon' => $s['battery_icon'],
            'refresh_time' => $s['refresh_time'],
            'show_date' => (bool)$s['show_date'],
            'show_caption' => (bool)$s['show_caption'],
            'weather' => (!empty($s['weather']) && $s['weather_lat'] !== null && $s['weather_lon'] !== null)
                ? ['lat' => (float)$s['weather_lat'], 'lon' => (float)$s['weather_lon']] : null,
        ],
        'tz' => tk_tz_info($s['timezone'], $now),
        'sd_format' => (int)($screen['state']['sd_format_req'] ?? 0),
        'ota' => ota_offer($screen),
    ]);
}

function device_ack(): void
{
    [$store, $screen] = device_open();
    $b = tk_json_in();
    $image = (string)($b['image'] ?? '');
    $key = (string)($b['show_key'] ?? '');
    if ($image !== 'welcome' && !tk_valid_image_id($image)) {
        $store->unlock();
        tk_error('Image invalide', 400, 'bad_request');
    }
    $removed = tk_ack($screen, tk_now(), $image, $key);
    $store->save($screen);
    foreach ($removed as $rid) {
        $store->deleteImageFiles($rid);
    }
    $store->unlock();
    tk_json_out(['ok' => true]);
}

/**
 * Remise à zéro demandée par le cadre (bouton maintenu 10 s) : le cadre, ses
 * photos, ses propriétaires et ses invités disparaissent du serveur. Le cadre
 * repart ensuite avec une nouvelle identité.
 */
function device_reset(): void
{
    [$store, $screen] = device_open();
    $store->destroy();
    tk_json_out(['ok' => true]);
}

function device_image(): void
{
    [$store, $screen] = device_open();
    $store->unlock();
    $img = (string)($_GET['img'] ?? '');
    if (!tk_valid_image_id($img) || !tk_find_image($screen, $img)) {
        tk_error('Image inconnue', 404, 'not_found');
    }
    $v = ($_GET['v'] ?? 'p') === 'l' ? 'l' : 'p';
    send_file($store->file($img, '_' . $v . '.z'), 'application/octet-stream', false);
}

// ---------------------------------------------------------------------------
// Appli : l'identifiant du cadre fait office de clé d'accès (il se partage).

function app_open(bool $lock): array
{
    $id = tk_normalize_id($_GET['screen'] ?? '');
    $store = new TkScreenStore($id);
    if (!tk_valid_screen_id($id) || !$store->exists()) {
        usleep(300000); // freine les essais d'identifiants au hasard
        tk_error('Aucun cadre ne correspond à ce code', 404, 'unknown_screen');
    }
    if ($lock) {
        $store->lock();
    }
    $screen = $store->load();
    if (!$screen) {
        tk_error('Données du cadre illisibles', 500, 'storage');
    }
    if (tk_is_blocked($screen, tk_app_hash())) {
        $store->unlock();
        tk_error('Le propriétaire de ce cadre vous en a retiré l’accès', 403, 'blocked');
    }
    return [$store, $screen];
}

function app_screen(): void
{
    [, $screen] = app_open(false);
    tk_json_out(['ok' => true, 'screen' => tk_public_screen($screen, tk_app_hash())]);
}

function require_owner(TkScreenStore $store, array $screen, ?string $appHash): void
{
    if (!tk_is_owner($screen, $appHash)) {
        $store->unlock();
        tk_error('Seul le propriétaire du cadre peut faire cela', 403, 'not_owner');
    }
}

function app_screen_update(): void
{
    [$store, $screen] = app_open(true);
    $me = tk_app_hash();
    require_owner($store, $screen, $me);
    $b = tk_json_in();
    $s = &$screen['settings'];
    $scheduleChanged = false;
    if (array_key_exists('name', $b)) {
        $name = tk_safe_text($b['name'], 40);
        if ($name !== '') {
            $s['name'] = $name;
        }
    }
    if (array_key_exists('rotation', $b)) {
        $r = (int)$b['rotation'];
        if (in_array($r, [0, 90, 180, 270], true)) {
            $s['rotation'] = $r;
        }
    }
    if (array_key_exists('refresh_time', $b) && preg_match('/^([01]\d|2[0-3]):[0-5]\d$/', (string)$b['refresh_time'])) {
        $scheduleChanged = $scheduleChanged || $s['refresh_time'] !== $b['refresh_time'];
        $s['refresh_time'] = $b['refresh_time'];
    }
    if (array_key_exists('timezone', $b) && in_array($b['timezone'], DateTimeZone::listIdentifiers(), true)) {
        $scheduleChanged = $scheduleChanged || $s['timezone'] !== $b['timezone'];
        $s['timezone'] = $b['timezone'];
    }
    if (array_key_exists('carousel', $b)) {
        $s['carousel'] = (bool)$b['carousel'];
    }
    if (array_key_exists('carousel_order', $b) && in_array($b['carousel_order'], ['sequential', 'random'], true)) {
        $s['carousel_order'] = $b['carousel_order'];
    }
    if (array_key_exists('carousel_every', $b) && in_array((int)$b['carousel_every'], TK_CAROUSEL_EVERY, true)) {
        $s['carousel_every'] = (int)$b['carousel_every'];
    }
    if (array_key_exists('battery_icon', $b) && in_array($b['battery_icon'], ['low', 'always', 'never'], true)) {
        $s['battery_icon'] = $b['battery_icon'];
    }
    if (array_key_exists('ota', $b)) {
        $s['ota'] = (bool)$b['ota'];
    }
    // Bandeau du bas : date, message des photos, météo d'un lieu
    if (array_key_exists('show_date', $b)) {
        $s['show_date'] = (bool)$b['show_date'];
    }
    if (array_key_exists('show_caption', $b)) {
        $s['show_caption'] = (bool)$b['show_caption'];
    }
    if (array_key_exists('weather_lat', $b) || array_key_exists('weather_lon', $b)) {
        $lat = $b['weather_lat'] ?? null;
        $lon = $b['weather_lon'] ?? null;
        if (is_numeric($lat) && is_numeric($lon) && abs((float)$lat) <= 90 && abs((float)$lon) <= 180) {
            $s['weather_lat'] = round((float)$lat, 4);
            $s['weather_lon'] = round((float)$lon, 4);
        } elseif ($lat === null && $lon === null) {
            $s['weather_lat'] = null;
            $s['weather_lon'] = null;
        }
    }
    if (array_key_exists('weather_place', $b)) {
        $s['weather_place'] = tk_safe_text($b['weather_place'], 60);
    }
    if (array_key_exists('weather', $b)) {
        $s['weather'] = (bool)$b['weather'] && $s['weather_lat'] !== null && $s['weather_lon'] !== null;
    }
    unset($s);
    // Formatage de la carte SD du cadre (à sa prochaine synchronisation)
    if (!empty($b['sd_format'])) {
        $screen['state']['sd_format_req'] = tk_now();
    }
    if ($scheduleChanged && $screen['state']['next_daily_at'] > 0) {
        $set = $screen['settings'];
        $screen['state']['next_daily_at'] = tk_next_slot(tk_now(), $set['refresh_time'], $set['timezone']);
    }
    $store->save($screen);
    $store->unlock();
    tk_json_out(['ok' => true, 'screen' => tk_public_screen($screen, $me)]);
}

function uploaded(string $field): ?array
{
    if (!isset($_FILES[$field]) || !is_array($_FILES[$field])) {
        return null;
    }
    $f = $_FILES[$field];
    if (($f['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK || !is_uploaded_file($f['tmp_name'])) {
        if (($f['error'] ?? 0) === UPLOAD_ERR_INI_SIZE) {
            tk_error("Fichier trop gros pour l'hébergeur (upload_max_filesize)", 413, 'too_large');
        }
        return null;
    }
    return $f;
}

function is_jpeg(string $path): bool
{
    $h = @file_get_contents($path, false, null, 0, 3);
    return $h === "\xFF\xD8\xFF";
}

/** Image du panneau compressée (deflate brut) : vérifie qu'elle se décompresse à la bonne taille. */
function check_panel_image(?array $f, int $expected): bool
{
    if (!$f || $f['size'] <= 0 || $f['size'] > $expected + 65536) {
        return false;
    }
    $raw = @gzinflate((string)file_get_contents($f['tmp_name']), $expected + 1);
    return $raw !== false && strlen($raw) === $expected;
}

/**
 * Envoi d'une photo, préparée par le téléphone en deux versions (portrait « p »
 * et paysage « l »), plus une vignette JPEG. dest = queue (pile, par défaut)
 * ou carousel (directement dans le carrousel, propriétaire uniquement).
 */
function app_upload(): void
{
    // Taille de l'envoi vérifiée avant tout le reste
    $lim = tk_upload_limits();
    $length = (int)($_SERVER['CONTENT_LENGTH'] ?? 0);
    if ($length > $lim['request']) {
        tk_error('Envoi trop gros (' . ceil($length / 1024) . ' Ko, ' . intdiv($lim['request'], 1024)
            . ' Ko au plus)', 413, 'too_large');
    }
    if ($length > 0 && empty($_FILES) && empty($_POST)) {
        // PHP a tout ignoré : envoi plus gros que post_max_size de l'hébergeur
        tk_error("Envoi refusé par l'hébergeur (post_max_size = " . ini_get('post_max_size') . ')', 413, 'too_large');
    }
    $p = uploaded('p');
    $l = uploaded('l');
    $thumb = uploaded('thumb');
    foreach (['p' => $p, 'l' => $l] as $f) {
        if ($f && $f['size'] > $lim['photo']) {
            tk_error('Photo trop lourde (' . ceil($f['size'] / 1024) . ' Ko, ' . intdiv($lim['photo'], 1024)
                . ' Ko au plus)', 413, 'too_large');
        }
    }
    if ($thumb && $thumb['size'] > $lim['thumb']) {
        tk_error('Vignette trop lourde (' . ceil($thumb['size'] / 1024) . ' Ko, ' . intdiv($lim['thumb'], 1024)
            . ' Ko au plus)', 413, 'too_large');
    }
    tk_rate_take('uploads', 'photos envoyées');

    [$store, $screen] = app_open(true);
    $cfg = tk_config();
    $me = tk_app_hash();
    $expected = intdiv((int)$screen['w'] * (int)$screen['h'], 2);
    if (!check_panel_image($p, $expected) || !check_panel_image($l, $expected)) {
        $store->unlock();
        tk_error("Image du panneau absente ou invalide (attendu $expected octets une fois décompressée)", 422, 'bad_bin');
    }
    if (!$thumb || !is_jpeg($thumb['tmp_name'])) {
        $store->unlock();
        tk_error('Vignette JPEG manquante ou invalide', 422, 'bad_thumb');
    }
    $dest = ($_POST['dest'] ?? 'queue') === 'carousel' ? 'carousel' : 'queue';
    if ($dest === 'carousel') {
        require_owner($store, $screen, $me);
    } elseif (count(tk_queue_ids($screen)) >= (int)($cfg['max_queue'] ?? 100)) {
        $store->unlock();
        tk_error('Trop de photos en attente sur ce cadre. Réessayez dans quelques jours.', 409, 'queue_full');
    }

    do {
        $id = tk_random_id(12);
    } while (tk_find_image($screen, $id));
    if (!move_uploaded_file($p['tmp_name'], $store->file($id, '_p.z')) ||
        !move_uploaded_file($l['tmp_name'], $store->file($id, '_l.z')) ||
        !move_uploaded_file($thumb['tmp_name'], $store->file($id, '_t.jpg'))) {
        $store->deleteImageFiles($id);
        $store->unlock();
        tk_error("Enregistrement de l'image impossible", 500, 'storage');
    }
    $screen['images'][] = [
        'id' => $id,
        'created_at' => tk_now(),
        'sender' => tk_safe_text($_POST['sender'] ?? '', 40),
        'caption' => tk_caption($_POST['caption'] ?? ''),
        'by' => $me ?? '',
        'size_p' => filesize($store->file($id, '_p.z')),
        'crc_p' => (int)hexdec(hash_file('crc32b', $store->file($id, '_p.z'))),
        'size_l' => filesize($store->file($id, '_l.z')),
        'crc_l' => (int)hexdec(hash_file('crc32b', $store->file($id, '_l.z'))),
        'shown_count' => 0,
        'last_shown_at' => 0,
        'queued' => $dest === 'queue',
        'in_carousel' => false,
    ];
    $removed = [];
    if ($dest === 'queue') {
        $screen['queue'][] = $id;
    } else {
        $removed = tk_carousel_add($screen, $id);
    }
    $store->save($screen);
    foreach ($removed as $rid) {
        $store->deleteImageFiles($rid);
    }
    $store->unlock();
    $pos = array_search($id, tk_queue_ids($screen), true);
    tk_json_out(['ok' => true, 'image' => $id, 'queue_position' => $pos === false ? null : $pos,
        'screen' => tk_public_screen($screen, $me)]);
}

/** Suppression : le propriétaire peut tout retirer, un invité seulement ses propres photos. */
function app_image_delete(): void
{
    [$store, $screen] = app_open(true);
    $me = tk_app_hash();
    $id = (string)($_GET['img'] ?? '');
    $img = tk_find_image($screen, $id);
    if (!$img) {
        $store->unlock();
        tk_error('Image inconnue', 404, 'not_found');
    }
    if (!tk_is_owner($screen, $me) && ($me === null || ($img['by'] ?? '') !== $me)) {
        $store->unlock();
        tk_error('Seul le propriétaire du cadre ou l’auteur de la photo peut la retirer', 403, 'not_owner');
    }
    tk_drop_image($screen, $id);
    $store->deleteImageFiles($id);
    $store->save($screen);
    $store->unlock();
    tk_json_out(['ok' => true, 'screen' => tk_public_screen($screen, $me)]);
}

/** Photo du cadre modifiable par l'appli : le propriétaire, ou l'auteur de la photo. */
function require_image_editor(TkScreenStore $store, array $screen, ?string $me, string $what): array
{
    $img = tk_find_image($screen, (string)($_GET['img'] ?? ''));
    if (!$img) {
        $store->unlock();
        tk_error('Image inconnue', 404, 'not_found');
    }
    if (!tk_is_owner($screen, $me) && ($me === null || ($img['by'] ?? '') !== $me)) {
        $store->unlock();
        tk_error('Seul le propriétaire du cadre ou l’auteur de la photo peut ' . $what, 403, 'not_owner');
    }
    return $img;
}

/**
 * « Afficher sur le cadre » : la photo du carrousel s'affiche à la prochaine
 * synchronisation du cadre (bouton « rafraîchir », ou rendez-vous quotidien),
 * puis le carrousel reprend à partir d'elle. JSON {cancel: true} : annule.
 */
function app_image_show(): void
{
    [$store, $screen] = app_open(true);
    $me = tk_app_hash();
    $img = require_image_editor($store, $screen, $me, 'la faire afficher');
    $b = tk_json_in();
    if (!empty($b['cancel'])) {
        if (($screen['state']['show_req']['id'] ?? null) === $img['id']) {
            $screen['state']['show_req'] = null;
        }
    } else {
        if (!tk_can_pick($screen)) {
            $store->unlock();
            tk_error('Le cadre doit d’abord passer au firmware 1.3.0', 409, 'fw_too_old');
        }
        if (!in_array($img['id'], tk_carousel_ids($screen), true)) {
            $store->unlock();
            tk_error('Seules les photos du carrousel peuvent être affichées à la demande', 409, 'not_in_carousel');
        }
        $screen['state']['show_req'] = ['id' => $img['id'], 't' => tk_now(), 'by' => $me];
    }
    $store->save($screen);
    $store->unlock();
    tk_json_out(['ok' => true, 'screen' => tk_public_screen($screen, $me)]);
}

/** Nouveau message d'une photo déjà envoyée (vide : sans message). JSON {caption}. */
function app_image_caption(): void
{
    [$store, $screen] = app_open(true);
    $me = tk_app_hash();
    $img = require_image_editor($store, $screen, $me, 'modifier son message');
    $b = tk_json_in();
    if (!array_key_exists('caption', $b) || !is_string($b['caption'])) {
        $store->unlock();
        tk_error('Message manquant', 400, 'bad_request');
    }
    $caption = tk_caption($b['caption']);
    foreach ($screen['images'] as &$i) {
        if ($i['id'] === $img['id']) {
            $i['caption'] = $caption;
        }
    }
    unset($i);
    $store->save($screen);
    $store->unlock();
    tk_json_out(['ok' => true, 'screen' => tk_public_screen($screen, $me)]);
}

/**
 * Signalement d'une photo par un membre du cadre : noté sur la photo (le
 * propriétaire le voit dans l'appli) et dans le journal des signalements que
 * l'administrateur du serveur traite (admin.php), avec un e-mail s'il le souhaite.
 */
function app_image_report(): void
{
    $me = tk_app_hash();
    if ($me === null) {
        tk_error('Clé d’appli manquante', 401, 'no_app_key');
    }
    [$store, $screen] = app_open(true);
    $id = (string)($_GET['img'] ?? '');
    $b = tk_json_in();
    $reason = in_array($b['reason'] ?? '', TK_REPORT_REASONS, true) ? $b['reason'] : 'other';
    $note = tk_safe_text($b['note'] ?? '', 300);
    $found = false;
    foreach ($screen['images'] as &$img) {
        if ($img['id'] !== $id) {
            continue;
        }
        $found = true;
        if (($img['by'] ?? '') === $me) {
            $store->unlock();
            tk_error('C’est votre photo : vous pouvez la retirer', 422, 'own_image');
        }
        $reports = is_array($img['reports'] ?? null) ? $img['reports'] : [];
        foreach ($reports as $r) {
            if (($r['by'] ?? '') === $me) {
                $store->unlock();
                tk_json_out(['ok' => true, 'already' => true, 'screen' => tk_public_screen($screen, $me)]);
            }
        }
        $reports[] = ['by' => $me, 't' => tk_now(), 'reason' => $reason];
        $img['reports'] = array_slice($reports, -20);
        $entry = ['id' => tk_random_id(10), 't' => tk_now(), 'screen' => $screen['id'], 'img' => $id,
            'reason' => $reason, 'note' => $note, 'sender' => (string)($img['sender'] ?? ''),
            'caption' => (string)($img['caption'] ?? ''), 'status' => 'open'];
    }
    unset($img);
    if (!$found) {
        $store->unlock();
        tk_error('Image inconnue', 404, 'not_found');
    }
    $store->save($screen);
    $store->unlock();
    tk_report_log_add($entry);
    tk_json_out(['ok' => true, 'screen' => tk_public_screen($screen, $me)]);
}

/** Le propriétaire bloque l'expéditeur d'une photo : ses photos sont retirées, il perd l'accès au cadre. */
function app_sender_block(): void
{
    [$store, $screen] = app_open(true);
    $me = tk_app_hash();
    require_owner($store, $screen, $me);
    $img = tk_find_image($screen, (string)($_GET['img'] ?? ''));
    if (!$img) {
        $store->unlock();
        tk_error('Image inconnue', 404, 'not_found');
    }
    $by = (string)($img['by'] ?? '');
    if ($by === '' || tk_is_owner($screen, $by)) {
        $store->unlock();
        tk_error('Impossible de bloquer l’expéditeur de cette photo', 422, 'cannot_block');
    }
    if (!tk_is_blocked($screen, $by)) {
        $screen['blocked'][] = ['by' => $by, 'name' => (string)($img['sender'] ?? ''), 't' => tk_now()];
    }
    $removed = [];
    foreach ($screen['images'] as $i) {
        if (($i['by'] ?? '') === $by) {
            $removed[] = $i['id'];
        }
    }
    foreach ($removed as $rid) {
        tk_drop_image($screen, $rid);
    }
    $store->save($screen);
    foreach ($removed as $rid) {
        $store->deleteImageFiles($rid);
    }
    $store->unlock();
    tk_json_out(['ok' => true, 'removed' => count($removed), 'screen' => tk_public_screen($screen, $me)]);
}

function app_sender_unblock(): void
{
    [$store, $screen] = app_open(true);
    $me = tk_app_hash();
    require_owner($store, $screen, $me);
    $bid = (string)(tk_json_in()['id'] ?? '');
    $screen['blocked'] = array_values(array_filter($screen['blocked'] ?? [], function ($b) use ($bid) {
        return tk_block_id($b['by']) !== $bid;
    }));
    $store->save($screen);
    $store->unlock();
    tk_json_out(['ok' => true, 'screen' => tk_public_screen($screen, $me)]);
}

function app_image_file(string $suffix): void
{
    [$store, $screen] = app_open(false);
    $id = (string)($_GET['img'] ?? '');
    if (!tk_valid_image_id($id) || !tk_find_image($screen, $id)) {
        tk_error('Image inconnue', 404, 'not_found');
    }
    send_file($store->file($id, $suffix), 'image/jpeg', true);
}

function send_file(string $path, string $type, bool $cacheable): void
{
    if (!is_file($path)) {
        tk_error('Fichier introuvable', 404, 'not_found');
    }
    header('Content-Type: ' . $type);
    header('Content-Length: ' . filesize($path));
    header('X-Content-Type-Options: nosniff');
    header($cacheable ? 'Cache-Control: private, max-age=86400' : 'Cache-Control: no-store');
    readfile($path);
    exit;
}

/** Message d'une photo : une ligne, 80 caractères et 180 octets au plus (émojis compris). */
function tk_caption($raw): string
{
    $t = tk_safe_text(preg_replace('/\s+/u', ' ', (string)$raw) ?? '', 80);
    while (strlen($t) > 180) {
        $t = preg_replace('/.$/us', '', $t);  // dernier caractère UTF-8
    }
    return trim($t);
}
