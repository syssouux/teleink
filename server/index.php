<?php
// index.php — page de diagnostic : vérifie que l'hébergement convient à TeleInk.

define('TELEINK', 1);
require __DIR__ . '/lib/common.php';
require __DIR__ . '/lib/store.php';
require __DIR__ . '/lib/ratelimit.php';
tk_redirect_https_pages();

$cfg = tk_config();
$lim = tk_upload_limits();
$checks = [];
$checks[] = ['PHP ' . PHP_VERSION, version_compare(PHP_VERSION, '7.4.0', '>='), 'PHP 7.4 ou plus est requis'];
$dataOk = is_dir($cfg['data_dir']) && is_writable($cfg['data_dir']);
$checks[] = ['Dossier de données accessible en écriture', $dataOk, 'Donnez les droits d’écriture au dossier « data »'];
$toBytes = function ($v) {
    $v = trim((string)$v);
    $n = (int)$v;
    switch (strtolower(substr($v, -1))) {
        case 'g': $n *= 1024;
        // no break
        case 'm': $n *= 1024;
        // no break
        case 'k': $n *= 1024;
    }
    return $n;
};
$upload = $toBytes(ini_get('upload_max_filesize'));
$post = $toBytes(ini_get('post_max_size'));
$checks[] = ['upload_max_filesize = ' . ini_get('upload_max_filesize'), $upload >= $lim['photo'],
    'Au moins ' . intdiv($lim['photo'], 1024) . ' Ko (max_photo_kb dans config.php)'];
$checks[] = ['post_max_size = ' . ini_get('post_max_size'), $post >= $lim['request'],
    'Au moins ' . intdiv($lim['request'], 1024) . ' Ko pour un envoi complet (deux versions + vignette)'];
$ip = tk_client_ip();
$fmtLim = function ($l) {
    if (!is_array($l) || (int)($l[0] ?? 0) <= 0) {
        return 'aucune';
    }
    $d = (int)($l[1] ?? 86400);
    $per = $d === 86400 ? 'jour' : ($d > 86400 ? round($d / 86400) . ' jours' : ($d === 3600 ? 'heure' : round($d / 3600) . ' h'));
    return (int)$l[0] . ' par ' . $per;
};
$checks[] = ['Extension JSON', function_exists('json_encode'), 'Activez l’extension json'];
$checks[] = ['Fuseaux horaires', class_exists('DateTimeZone'), 'Extension date requise'];
$allOk = !in_array(false, array_column($checks, 1), true);
header('Content-Type: text/html; charset=utf-8');
?><!doctype html>
<html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Serveur TeleInk</title>
<style>
body{font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;max-width:560px;margin:40px auto;padding:0 16px;background:#f6f2ea;color:#1d1b19}
li{margin:8px 0;list-style:none} .ok{color:#2e7d4f} .ko{color:#b8322a} code{background:#fff;padding:2px 6px;border-radius:6px}
</style></head><body>
<h1>Serveur TeleInk <?= htmlspecialchars(TK_SERVER_VERSION) ?></h1>
<p><?= $allOk ? 'Tout est prêt.' : 'Quelques réglages sont à corriger :' ?></p>
<ul>
<?php foreach ($checks as [$label, $ok, $hint]): ?>
  <li class="<?= $ok ? 'ok' : 'ko' ?>"><?= $ok ? '✔' : '✘' ?> <?= htmlspecialchars($label) ?><?= $ok ? '' : ' — ' . htmlspecialchars($hint) ?></li>
<?php endforeach; ?>
</ul>
<p>Adresse à saisir dans l’appli : <code><?= htmlspecialchars(tk_base_url()) ?></code></p>
<p>Envois : <?= intdiv($lim['photo'], 1024) ?> Ko par photo, <?= intdiv($lim['thumb'], 1024) ?> Ko par vignette.
Limites par connexion : nouveaux cadres <?= htmlspecialchars($fmtLim($cfg['limit_new_frames'] ?? null)) ?>,
photos <?= htmlspecialchars($fmtLim($cfg['limit_uploads'] ?? null)) ?>.
Votre connexion est vue comme <code><?= htmlspecialchars($ip) ?></code><?= tk_ip_private($ip)
    ? ' — adresse privée : si c’est aussi le cas depuis un téléphone en 4G, l’hébergeur masque les adresses et toutes les connexions partagent les mêmes limites.' : '.' ?></p>
</body></html>
