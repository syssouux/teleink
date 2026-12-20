<?php
// common.php — outils partagés (configuration, JSON, identifiants, URL).
// Compatible PHP 7.4 à 8.x.

if (!defined('TELEINK')) {
    define('TELEINK', 1);
}
define('TK_SERVER_VERSION', '1.3.0');

// Rythmes proposés pour le carrousel (minutes) : 6 h, 12 h, 1 j, 2 j, 1 semaine.
// Chaque changement est un rafraîchissement complet de l'écran : pas moins de 6 h.
const TK_CAROUSEL_EVERY = [360, 720, 1440, 2880, 10080];
define('TK_ID_ALPHABET', '0123456789ABCDEFGHJKMNPQRSTVWXYZ'); // base32 Crockford

function tk_config(): array
{
    static $cfg = null;
    if ($cfg === null) {
        // TELEINK_CONFIG permet aux tests automatiques d'utiliser un autre fichier
        $path = getenv('TELEINK_CONFIG') ?: (__DIR__ . '/../config.php');
        $cfg = require $path;
        if (!is_dir($cfg['data_dir'])) {
            @mkdir($cfg['data_dir'], 0700, true);
        }
    }
    return $cfg;
}

/** Heure courante. En mode test uniquement, l'en-tête X-TeleInk-Test-Now la simule. */
function tk_now(): int
{
    if (!empty(tk_config()['test_mode'])) {
        $t = tk_header('X-TeleInk-Test-Now');
        if ($t !== '' && ctype_digit($t)) {
            return (int)$t;
        }
    }
    return time();
}

function tk_json_out(array $data, int $status = 200): void
{
    http_response_code($status);
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-store');
    header('X-Content-Type-Options: nosniff');
    echo json_encode($data, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

function tk_error(string $message, int $status = 400, string $code = 'error'): void
{
    tk_json_out(['ok' => false, 'error' => $message, 'code' => $code], $status);
}

function tk_json_in(): array
{
    static $body = null;
    if ($body === null) {
        $raw = file_get_contents('php://input');
        $body = [];
        if ($raw !== false && $raw !== '') {
            $decoded = json_decode($raw, true);
            if (is_array($decoded)) {
                $body = $decoded;
            }
        }
    }
    return $body;
}

/** Normalise un identifiant de cadre saisi par un humain ("abcde-fghjk" -> "ABCDEFGHJK"). */
function tk_normalize_id($raw): string
{
    $s = strtoupper(preg_replace('/[^0-9A-Za-z]/', '', (string)$raw));
    // Confusions courantes en base32 Crockford
    $s = strtr($s, ['O' => '0', 'I' => '1', 'L' => '1']);
    return $s;
}

function tk_valid_screen_id(string $id): bool
{
    return (bool)preg_match('/^[0-9A-HJKMNP-TV-Z]{10}$/', $id);
}

function tk_valid_image_id(string $id): bool
{
    return (bool)preg_match('/^[0-9A-HJKMNP-TV-Z]{12}$/', $id);
}

function tk_random_id(int $len): string
{
    $alpha = TK_ID_ALPHABET;
    $out = '';
    $bytes = random_bytes($len);
    for ($i = 0; $i < $len; $i++) {
        $out .= $alpha[ord($bytes[$i]) & 31];
    }
    return $out;
}

function tk_format_id(string $id): string
{
    return strlen($id) === 10 ? substr($id, 0, 5) . '-' . substr($id, 5) : $id;
}

/**
 * Pages perso Free : l'ancienne adresse <login>.free.fr n'existe qu'en HTTP ;
 * la même page est servie en HTTPS sur <login>.pages-perso.free.fr. Renvoie
 * l'hôte HTTPS correspondant, ou null si $host n'est pas une ancienne adresse Free.
 */
function tk_free_https_host(string $host): ?string
{
    $host = strtolower($host);
    if (!preg_match('/^([a-z0-9-]{1,63})\.free\.fr$/', $host, $m)) {
        return null;
    }
    $notPages = ['www', 'ftpperso', 'assistance', 'portail', 'subscribe', 'adsl', 'mail', 'imp', 'pages-perso'];
    return in_array($m[1], $notPages, true) ? null : $m[1] . '.pages-perso.free.fr';
}

/** Les pages web ouvertes sur l'ancienne adresse HTTP de Free sont renvoyées vers HTTPS. */
function tk_redirect_https_pages(): void
{
    $host = $_SERVER['HTTP_HOST'] ?? '';
    $https = tk_free_https_host($host);
    if ($https !== null && ($_SERVER['REQUEST_METHOD'] ?? 'GET') === 'GET') {
        header('Location: https://' . $https . ($_SERVER['REQUEST_URI'] ?? '/'), true, 301);
        exit;
    }
}

function tk_base_url(): string
{
    $cfg = tk_config();
    if (!empty($cfg['base_url'])) {
        return rtrim($cfg['base_url'], '/');
    }
    $host = $_SERVER['HTTP_HOST'] ?? ($_SERVER['SERVER_NAME'] ?? 'localhost');
    $dir = rtrim(str_replace('\\', '/', dirname($_SERVER['SCRIPT_NAME'] ?? '/')), '/');
    // Ancienne adresse Free (HTTP seulement) : on donne toujours l'adresse HTTPS
    $free = tk_free_https_host($host);
    if ($free !== null) {
        return 'https://' . $free . $dir;
    }
    // HTTPS souvent terminé par un frontal (pages perso Free…) : on regarde partout
    $https = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off')
        || strtolower($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https'
        || strtolower($_SERVER['HTTP_X_FORWARDED_SSL'] ?? '') === 'on'
        || strtolower($_SERVER['REQUEST_SCHEME'] ?? '') === 'https'
        || (($_SERVER['SERVER_PORT'] ?? '') === '443')
        || preg_match('/\.pages-perso\.free\.fr$/i', $host);
    return ($https ? 'https' : 'http') . '://' . $host . $dir;
}

/** Tailles maximales acceptées pour un envoi (octets), d'après config.php. */
function tk_upload_limits(): array
{
    $cfg = tk_config();
    // Une image tramée en 6 couleurs ne dépasse jamais ≈ 630 Ko compressée (au
    // pire 36 valeurs d'octet équiprobables) : 700 Ko ne refuse aucune vraie photo.
    $photo = max(200, min(1024, (int)($cfg['max_photo_kb'] ?? 700))) * 1024;
    $thumb = max(50, min(600, (int)($cfg['max_thumb_kb'] ?? 250))) * 1024;
    return ['photo' => $photo, 'thumb' => $thumb, 'request' => 2 * $photo + $thumb + 64 * 1024];
}

function tk_join_url(string $screenId): string
{
    return tk_base_url() . '/join.php?id=' . $screenId;
}

/**
 * Décalage horaire du fuseau à l'instant $now, et prochain changement d'heure :
 * le cadre calcule ainsi la date locale (bandeau) sans connaître les fuseaux.
 */
function tk_tz_info(string $tz, int $now): array
{
    try {
        $zone = new DateTimeZone($tz);
    } catch (Exception $e) {
        $zone = new DateTimeZone('Europe/Paris');
    }
    $tr = $zone->getTransitions($now, $now + 400 * 86400);
    $offset = $tr ? (int)$tr[0]['offset'] : 0;
    $next = isset($tr[1]) ? ['next' => (int)$tr[1]['ts'], 'next_offset' => (int)$tr[1]['offset']]
        : ['next' => 0, 'next_offset' => $offset];
    return ['offset' => $offset] + $next;
}

/** Prochaine occurrence de "HH:MM" (heure locale du fuseau) strictement après $after. */
function tk_next_slot(int $after, string $hhmm, string $tz): int
{
    try {
        $zone = new DateTimeZone($tz);
    } catch (Exception $e) {
        $zone = new DateTimeZone('Europe/Paris');
    }
    if (!preg_match('/^(\d{1,2}):(\d{2})$/', $hhmm, $m)) {
        $m = [0, 7, 0];
    }
    $h = max(0, min(23, (int)$m[1]));
    $mi = max(0, min(59, (int)$m[2]));
    $d = (new DateTime('@' . $after))->setTimezone($zone);
    $d->setTime($h, $mi, 0);
    $guard = 0;
    while ($d->getTimestamp() <= $after && $guard++ < 3) {
        $d->modify('+1 day');
        $d->setTime($h, $mi, 0); // reste juste lors des changements d'heure
    }
    return $d->getTimestamp();
}

function tk_header(string $name): string
{
    $key = 'HTTP_' . strtoupper(str_replace('-', '_', $name));
    return isset($_SERVER[$key]) ? trim((string)$_SERVER[$key]) : '';
}

function tk_safe_text($v, int $max): string
{
    $s = trim((string)$v);
    $s = preg_replace('/[\x00-\x1F\x7F]/u', '', $s);
    if (function_exists('mb_substr')) {
        return mb_substr($s, 0, $max, 'UTF-8');
    }
    return substr($s, 0, $max);
}
