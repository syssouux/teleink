<?php
// ratelimit.php — limites par adresse IP (nouveaux cadres, photos envoyées).
//
// Les adresses ne sont jamais écrites en clair : seulement une empreinte HMAC
// avec un secret propre au serveur (data/secret.php), effacée à la fin de sa
// période. Une adresse IPv6 compte pour son /64 (un foyer en reçoit un entier).
//
//   data/ratelimit.php   {"<action>": {"<empreinte>": [début de période, nombre]}}

/** Adresse du client. Derrière un frontal (adresse privée), dernière adresse publique de X-Forwarded-For. */
function tk_client_ip(): string
{
    $remote = (string)($_SERVER['REMOTE_ADDR'] ?? '');
    if ($remote !== '' && !tk_ip_private($remote)) {
        return $remote;
    }
    $xff = (string)($_SERVER['HTTP_X_FORWARDED_FOR'] ?? '');
    foreach (array_reverse(array_map('trim', explode(',', $xff))) as $ip) {
        if (filter_var($ip, FILTER_VALIDATE_IP) && !tk_ip_private($ip)) {
            return $ip;
        }
    }
    return $remote;
}

function tk_ip_private(string $ip): bool
{
    return filter_var($ip, FILTER_VALIDATE_IP, FILTER_FLAG_NO_PRIV_RANGE | FILTER_FLAG_NO_RES_RANGE) === false;
}

/** Secret du serveur (créé au premier usage). */
function tk_server_secret(): string
{
    $path = tk_config()['data_dir'] . '/secret.php';
    $raw = @file_get_contents($path);
    if (is_string($raw) && preg_match('/([0-9a-f]{64})/', $raw, $m)) {
        return $m[1];
    }
    $secret = bin2hex(random_bytes(32));
    @file_put_contents($path, TK_GUARD . $secret . "\n", LOCK_EX);
    return $secret;
}

/** Empreinte de l'adresse du client (IPv6 : son /64). */
function tk_ip_key(string $ip): string
{
    $bin = @inet_pton($ip);
    if ($bin === false) {
        $bin = $ip;
    } elseif (strlen($bin) === 16) {
        $bin = substr($bin, 0, 8);
    }
    return substr(hash_hmac('sha256', $bin, tk_server_secret()), 0, 20);
}

/**
 * Compte une action ($action = new_frames ou uploads, réglée dans config.php par
 * limit_<action> = [nombre, secondes]). Si la limite est déjà atteinte, répond
 * 429 avec le délai d'attente et s'arrête.
 */
function tk_rate_take(string $action, string $what): void
{
    $lim = tk_config()['limit_' . $action] ?? null;
    if (!is_array($lim) || (int)($lim[0] ?? 0) <= 0) {
        return;
    }
    $max = (int)$lim[0];
    $period = max(60, (int)($lim[1] ?? 86400));
    $now = tk_now();
    $key = tk_ip_key(tk_client_ip());

    $dir = tk_config()['data_dir'];
    $lock = @fopen($dir . '/ratelimit.lock', 'c');
    if (!$lock || !flock($lock, LOCK_EX)) {
        return; // pas de verrou : on laisse passer plutôt que de bloquer la famille
    }
    $path = $dir . '/ratelimit.php';
    $raw = @file_get_contents($path);
    if (is_string($raw) && strpos($raw, TK_GUARD) === 0) {
        $raw = substr($raw, strlen(TK_GUARD));
    }
    $all = is_string($raw) ? json_decode($raw, true) : null;
    $all = is_array($all) ? $all : [];
    $rows = is_array($all[$action] ?? null) ? $all[$action] : [];
    // On oublie les périodes terminées
    $rows = array_filter($rows, function ($r) use ($now, $period) {
        return is_array($r) && (int)$r[0] + $period > $now;
    });
    $row = $rows[$key] ?? [$now, 0];
    if ((int)$row[1] >= $max) {
        flock($lock, LOCK_UN);
        fclose($lock);
        $wait = (int)$row[0] + $period - $now;
        $hours = (int)ceil($wait / 3600);
        $delay = $wait < 3600 ? ceil($wait / 60) . ' min' : $hours . ' h';
        header('Retry-After: ' . max(1, $wait));
        tk_json_out(['ok' => false, 'code' => 'rate_limited', 'retry_after' => $wait,
            'error' => "Trop de $what depuis cette connexion : réessayez dans $delay"], 429);
    }
    $rows[$key] = [(int)$row[0], (int)$row[1] + 1];
    $all[$action] = $rows;
    $tmp = $path . '.tmp';
    if (@file_put_contents($tmp, TK_GUARD . json_encode($all)) !== false) {
        @rename($tmp, $path);
    }
    flock($lock, LOCK_UN);
    fclose($lock);
}
