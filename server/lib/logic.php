<?php
// logic.php — ce que le cadre doit afficher.
//
// Deux sources de photos :
//  - la PILE : photos envoyées par la famille (invités comme propriétaire).
//    Une par jour, à l'heure choisie, dans l'ordre d'envoi. Elle passe avant tout.
//  - le CARROUSEL : photos gardées dans la mémoire du cadre, qu'il fait tourner
//    lui-même, sans WiFi, au rythme choisi par le propriétaire. Une photo de la
//    pile rejoint le carrousel après son affichage ; le propriétaire peut aussi
//    y envoyer des photos directement.
// Le bouton du cadre passe tout de suite à la photo suivante (pile, sinon carrousel).
// Aucune photo : écran d'accueil.
//
// Chaque photo existe en deux versions préparées par le téléphone : « p »
// (portrait, 1200 x 1600) et « l » (paysage, 1600 x 1200). Le serveur fournit au
// cadre celle qui correspond à son orientation ; le retournement à 180° est fait
// par le cadre lui-même.

const TK_DUE_TOLERANCE = 300; // un réveil jusqu'à 5 min en avance compte comme à l'heure


/** Nombre de photos que le carrousel peut garder : bien plus avec une carte SD. */
function tk_carousel_max(array $screen): int
{
    $cfg = tk_config();
    $sd = ($screen['state']['storage']['medium'] ?? 'flash') === 'sd';
    return max(2, (int)($sd ? ($cfg['carousel_max_sd'] ?? 1000) : ($cfg['carousel_max'] ?? 80)));
}

function tk_find_image(array $screen, ?string $id): ?array
{
    if ($id === null) {
        return null;
    }
    foreach ($screen['images'] as $img) {
        if ($img['id'] === $id) {
            return $img;
        }
    }
    return null;
}

/** Version d'image adaptée au cadre : 'p' (portrait) ou 'l' (paysage). */
function tk_variant(array $screen): string
{
    $r = (int)$screen['settings']['rotation'];
    return ($r === 90 || $r === 270) ? 'l' : 'p';
}

function tk_queue_ids(array $screen): array
{
    $q = [];
    foreach ($screen['queue'] as $id) {
        $img = tk_find_image($screen, $id);
        if ($img && !empty($img['queued'])) {
            $q[] = $id;
        }
    }
    return $q;
}

function tk_carousel_ids(array $screen): array
{
    $c = [];
    foreach ($screen['carousel'] ?? [] as $id) {
        $img = tk_find_image($screen, $id);
        if ($img && empty($img['queued'])) {
            $c[] = $id;
        }
    }
    return $c;
}

function tk_welcome_key(array $screen): string
{
    $s = $screen['settings'];
    return 'welcome:' . (int)$s['rotation'] . ':' . sprintf('%08x', crc32($s['name'] . '|' . $s['refresh_time']));
}

function tk_image_key(string $imageId, string $variant): string
{
    return $imageId . ':' . $variant;
}

/** Photo désignée par une clé d'affichage "<image>:<version>", sinon null. */
function tk_key_image(string $key): ?string
{
    if (preg_match('/^([0-9A-Z]{12}):[pl]$/', $key, $m)) {
        return $m[1];
    }
    return null;
}

function tk_device_image_url(string $imageId, string $variant): string
{
    return tk_base_url() . '/api.php?a=device_image&img=' . $imageId . '&v=' . $variant;
}

/** Retire une photo de la liste (sans toucher aux fichiers). */
function tk_drop_image(array &$screen, string $id): void
{
    $keep = function ($x) use ($id) {
        return $x !== $id;
    };
    $screen['images'] = array_values(array_filter($screen['images'], function ($i) use ($id) {
        return $i['id'] !== $id;
    }));
    $screen['queue'] = array_values(array_filter($screen['queue'], $keep));
    $screen['carousel'] = array_values(array_filter($screen['carousel'] ?? [], $keep));
    if (($screen['state']['show_req']['id'] ?? null) === $id) {
        $screen['state']['show_req'] = null;
    }
}

/**
 * Ajoute une photo au carrousel. S'il dépasse la capacité de la mémoire du
 * cadre, les plus anciennes photos du carrousel (sauf celle à l'écran) sont
 * supprimées. Retourne les identifiants supprimés (fichiers à effacer).
 */
function tk_carousel_add(array &$screen, string $id): array
{
    if (!isset($screen['carousel'])) {
        $screen['carousel'] = [];
    }
    foreach ($screen['images'] as &$img) {
        if ($img['id'] === $id) {
            $img['queued'] = false;
            $img['in_carousel'] = true;
        }
    }
    unset($img);
    $screen['queue'] = array_values(array_filter($screen['queue'], function ($q) use ($id) {
        return $q !== $id;
    }));
    if (!in_array($id, $screen['carousel'], true)) {
        $screen['carousel'][] = $id;
    }
    // Au-delà de la capacité, la plus ancienne photo laisse sa place. Une seule à
    // la fois : si la carte SD a été retirée, le carrousel n'est pas vidé d'un coup
    // (le cadre garde de lui-même les plus récentes qui tiennent dans sa mémoire).
    $removed = [];
    $cap = tk_carousel_max($screen);
    while (count($screen['carousel']) > $cap && count($removed) < 1) {
        $victim = null;
        foreach ($screen['carousel'] as $cid) {
            if ($cid !== $screen['state']['current'] && $cid !== $id) {
                $victim = $cid;
                break;
            }
        }
        if ($victim === null) {
            break;
        }
        tk_drop_image($screen, $victim);
        $removed[] = $victim;
    }
    return $removed;
}

/**
 * Le cadre confirme avoir affiché $key. Une photo de la pile rejoint alors le
 * carrousel. Retourne les photos supprimées (fichiers à effacer).
 */
function tk_ack(array &$screen, int $now, string $imageId, string $key): array
{
    $st = &$screen['state'];
    $removed = [];
    $pending = $st['pending'];
    if ($imageId === 'welcome') {
        $st['current'] = 'welcome';
    } elseif (($img = tk_find_image($screen, $imageId)) !== null) {
        if ($st['current'] !== $imageId) {
            $st['current'] = $imageId;
            $st['last_change_at'] = $now;
            foreach ($screen['images'] as &$i) {
                if ($i['id'] === $imageId) {
                    $i['shown_count'] = (int)$i['shown_count'] + 1;
                    $i['last_shown_at'] = $now;
                }
            }
            unset($i);
        }
        if (!empty($img['queued'])) {
            $removed = tk_carousel_add($screen, $imageId);
        }
    }
    $st['shown_key'] = $key;
    if (($st['show_req']['id'] ?? null) === $imageId) {
        $st['show_req'] = null;
    }
    if ($pending && $pending['key'] === $key) {
        if (!empty($pending['due'])) {
            $set = $screen['settings'];
            $st['next_daily_at'] = tk_next_slot($now + 60, $set['refresh_time'], $set['timezone']);
        }
        $st['pending'] = null;
    }
    return $removed;
}

/** Version du firmware à partir de laquelle le cadre sait afficher une photo demandée. */
const TK_FW_PICK = 130;

/** Le cadre sait-il afficher une photo demandée dans l'appli (firmware 1.3.0 et plus) ? */
function tk_can_pick(array $screen): bool
{
    return (int)($screen['fw_code'] ?? 0) >= TK_FW_PICK;
}

/** Demande d'affichage en cours, si sa photo est toujours au carrousel. */
function tk_show_req(array $screen): ?array
{
    $req = $screen['state']['show_req'] ?? null;
    if (!is_array($req) || !in_array($req['id'] ?? '', tk_carousel_ids($screen), true)) {
        return null;
    }
    return $req;
}

/** Ce que le cadre affiche d'après sa propre déclaration (photo du carrousel changée hors ligne). */
function tk_note_shown(array &$screen, int $now, string $shownKey): void
{
    $st = &$screen['state'];
    $id = tk_key_image($shownKey);
    if ($id !== null && ($st['show_req']['id'] ?? null) === $id) {
        $st['show_req'] = null;  // accusé perdu : la photo demandée est bien à l'écran
    }
    if ($id !== null && tk_find_image($screen, $id) && $st['current'] !== $id) {
        $st['current'] = $id;
        $st['last_change_at'] = $now;
        foreach ($screen['images'] as &$i) {
            if ($i['id'] === $id) {
                $i['shown_count'] = (int)$i['shown_count'] + 1;
                $i['last_shown_at'] = $now;
            }
        }
        unset($i);
    } elseif (strpos($shownKey, 'welcome') === 0) {
        $st['current'] = 'welcome';
    }
}

/**
 * Réponse à une synchronisation du cadre. Modifie $screen (état) et retourne
 * [réponse, photos supprimées].
 */
function tk_sync(array &$screen, int $now, string $reason, string $shownKey): array
{
    $removed = [];
    $st = &$screen['state'];
    // Accusé perdu (coupure WiFi juste après l'affichage) : la clé fait foi
    $sid = tk_key_image($shownKey);
    if ($sid !== null && in_array($sid, tk_queue_ids($screen), true)) {
        $removed = tk_ack($screen, $now, $sid, $shownKey);
    }
    tk_note_shown($screen, $now, $shownKey);

    $set = $screen['settings'];
    $v = tk_variant($screen);
    $queue = tk_queue_ids($screen);
    $carousel = tk_carousel_ids($screen);
    $current = $st['current'];
    $curIsImage = $current !== null && $current !== 'welcome' && tk_find_image($screen, $current) !== null;
    // « button » : ancien firmware (un seul usage des boutons : photo suivante) ;
    // « refresh » : bouton « rafraîchir » (firmware 1.3.0), les flèches changent
    // de photo sans WiFi.
    $button = $reason === 'button' || $reason === 'refresh';
    $req = tk_can_pick($screen) ? tk_show_req($screen) : null;
    $due = !$button && ($st['next_daily_at'] == 0 || $now >= $st['next_daily_at'] - TK_DUE_TOLERANCE);
    $nextSlot = tk_next_slot($now + 60, $set['refresh_time'], $set['timezone']);

    if (!$screen['images']) {
        $show = ['type' => 'welcome', 'key' => tk_welcome_key($screen)];
    } elseif ($req && !($queue && $due)) {
        // Photo demandée dans l'appli (la photo du jour garde la priorité à son heure)
        $id = $req['id'];
        $img = tk_find_image($screen, $id);
        $show = [
            'type' => 'pick',
            'id' => $id,
            'key' => tk_image_key($id, $v),
            'url' => tk_device_image_url($id, $v),
            'zsize' => (int)$img['size_' . $v],
            'crc32' => (int)$img['crc_' . $v],
            'caption' => (string)($img['caption'] ?? ''),
            'sender' => (string)($img['sender'] ?? ''),
        ];
    } elseif ($queue && ($due || $button || !$curIsImage)) {
        $id = $queue[0];
        $img = tk_find_image($screen, $id);
        $show = [
            'type' => 'image',
            'id' => $id,
            'key' => tk_image_key($id, $v),
            'url' => tk_device_image_url($id, $v),
            'zsize' => (int)$img['size_' . $v],
            'crc32' => (int)$img['crc_' . $v],
            'caption' => (string)($img['caption'] ?? ''),
            'sender' => (string)($img['sender'] ?? ''),
        ];
    } elseif ($carousel) {
        // Le cadre choisit lui-même la photo dans sa mémoire ; il doit changer
        // tout de suite si on appuie sur le bouton ou si la photo affichée a disparu.
        $show = ['type' => 'carousel', 'advance' => $reason === 'button' || !in_array($current, $carousel, true)];
    } else {
        $show = ['type' => 'keep'];
    }

    if ($show['type'] === 'image' || $show['type'] === 'welcome') {
        $changes = $shownKey !== $show['key'];
        $st['pending'] = $changes ? ['key' => $show['key'], 'due' => $due, 'at' => $now] : null;
        if ($due && !$changes) {
            $st['next_daily_at'] = $nextSlot;
        }
    } else {
        $st['pending'] = null;
        if ($due) {
            $st['next_daily_at'] = $nextSlot;
        }
    }
    if ($st['next_daily_at'] == 0) {
        $st['next_daily_at'] = $nextSlot;
    }
    $nextDaily = ($due || $st['next_daily_at'] <= $now) ? $nextSlot : (int)$st['next_daily_at'];
    $st['next_wake_at'] = $nextDaily;

    // Liste compacte (elle peut compter des milliers de photos avec une carte SD) :
    // [id, taille, crc] ou [id, taille, crc, message, prénom]
    $items = [];
    foreach ($carousel as $cid) {
        $img = tk_find_image($screen, $cid);
        $it = [$cid, (int)$img['size_' . $v], (int)$img['crc_' . $v]];
        if (($img['caption'] ?? '') !== '') {
            $it[] = $img['caption'];
            $it[] = (string)($img['sender'] ?? '');
        }
        $items[] = $it;
    }

    return [[
        'show' => $show,
        'variant' => $v,
        'carousel' => [
            'enabled' => !empty($set['carousel']),
            'order' => $set['carousel_order'],
            'every_min' => (int)$set['carousel_every'],
            'items' => $items,
        ],
        'next_wake_s' => max(60, $nextDaily - $now),
        'next_daily_s' => max(60, $nextDaily - $now),
    ], $removed];
}

/** Estimation de l'heure d'affichage de chaque photo de la pile : [id => timestamp]. */
function tk_queue_schedule(array $screen, array $queue): array
{
    $st = $screen['state'];
    $set = $screen['settings'];
    $slot = (int)$st['next_daily_at'];
    if ($slot <= 0 || !$queue) {
        return [];
    }
    $out = [];
    foreach ($queue as $id) {
        $out[$id] = $slot;
        $slot = tk_next_slot($slot + 60, $set['refresh_time'], $set['timezone']);
    }
    return $out;
}

function tk_app_hash(): ?string
{
    $k = strtolower(tk_header('X-TeleInk-App') ?: (string)($_GET['app'] ?? ''));
    return preg_match('/^[0-9a-f]{32}$/', $k) ? hash('sha256', $k) : null;
}

function tk_is_owner(array $screen, ?string $appHash): bool
{
    return $appHash !== null && in_array($appHash, $screen['owners'] ?? [], true);
}

/** Expéditeur bloqué par le propriétaire de ce cadre. */
function tk_is_blocked(array $screen, ?string $appHash): bool
{
    if ($appHash === null) {
        return false;
    }
    foreach ($screen['blocked'] ?? [] as $b) {
        if (($b['by'] ?? '') === $appHash) {
            return true;
        }
    }
    return false;
}

/** Identifiant court d'un expéditeur bloqué (pour le débloquer depuis l'appli). */
function tk_block_id(string $by): string
{
    return substr($by, 0, 12);
}

/** Vue d'un cadre pour l'appli (sans les secrets). */
function tk_public_screen(array $screen, ?string $appHash = null): array
{
    $base = tk_base_url();
    $queue = tk_queue_ids($screen);
    $carousel = tk_carousel_ids($screen);
    $schedule = tk_queue_schedule($screen, $queue);
    $images = [];
    $owner = tk_is_owner($screen, $appHash);
    foreach ($screen['images'] as $img) {
        $pos = array_search($img['id'], $queue, true);
        $reports = is_array($img['reports'] ?? null) ? $img['reports'] : [];
        $reportedByMe = false;
        foreach ($reports as $r) {
            $reportedByMe = $reportedByMe || ($appHash !== null && ($r['by'] ?? '') === $appHash);
        }
        $images[] = [
            'id' => $img['id'],
            'created_at' => (int)$img['created_at'],
            'sender' => $img['sender'] ?? '',
            'mine' => $appHash !== null && ($img['by'] ?? '') === $appHash,
            'reports' => $owner ? count($reports) : 0,   // nombre de signalements (propriétaire seulement)
            'reported_by_me' => $reportedByMe,
            'can_block' => $owner && ($img['by'] ?? '') !== '' && !tk_is_owner($screen, $img['by']),
            'shown_count' => (int)$img['shown_count'],
            'last_shown_at' => (int)($img['last_shown_at'] ?? 0),
            'queued' => $pos !== false,
            'queue_position' => $pos === false ? null : $pos,
            'show_at' => $schedule[$img['id']] ?? null,
            'in_carousel' => in_array($img['id'], $carousel, true),
            // n° dans le carrousel (1 = la plus ancienne, ordre du mode « dans l'ordre »)
            'carousel_number' => ($n = array_search($img['id'], $carousel, true)) === false ? null : $n + 1,
            'caption' => (string)($img['caption'] ?? ''),
            'thumb_url' => $base . '/api.php?a=thumb&screen=' . $screen['id'] . '&img=' . $img['id']
                . '&v=' . $img['crc_p'],
        ];
    }
    usort($images, function ($a, $b) {
        return $b['created_at'] <=> $a['created_at'];
    });
    $st = $screen['state'];
    return [
        'id' => $screen['id'],
        'model' => $screen['model'],
        'width' => (int)$screen['w'],
        'height' => (int)$screen['h'],
        'fw' => $screen['fw'],
        'is_owner' => $owner,
        'has_owner' => !empty($screen['owners']),
        'settings' => $screen['settings'],
        'carousel_max' => tk_carousel_max($screen),
        'upload_limits' => array_intersect_key(tk_upload_limits(), ['photo' => 1, 'thumb' => 1]),
        'palette' => tk_config()['palette'],
        'join_url' => tk_join_url($screen['id']),
        'current' => $st['current'],
        'can_show' => tk_can_pick($screen),
        'show_request' => ($req = tk_show_req($screen)) ? ['id' => $req['id'], 't' => (int)$req['t']] : null,
        'queue' => $queue,
        'carousel' => $carousel,
        'images' => $images,
        'status' => [
            'last_sync_at' => (int)$st['last_sync_at'],
            'next_wake_at' => (int)$st['next_wake_at'],
            'next_daily_at' => (int)$st['next_daily_at'],
            'battery_mv' => $st['battery_mv'],
            'battery_pct' => $st['battery_pct'],
            'plugged' => (bool)$st['plugged'],
            'charging' => (bool)$st['charging'],
            'rssi' => $st['rssi'],
            'fails' => (int)$st['fails'],
            'last_reason' => $st['last_reason'],
            'storage' => $st['storage'],
            'sd_format_pending' => !empty($st['sd_format_req']),
        ],
        'history' => array_reverse($screen['history'] ?? []),
        'blocked' => $owner ? array_map(function ($b) {
            return ['id' => tk_block_id($b['by']), 'name' => (string)($b['name'] ?? ''), 't' => (int)($b['t'] ?? 0)];
        }, $screen['blocked'] ?? []) : [],
    ];
}
