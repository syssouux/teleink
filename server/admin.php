<?php
// admin.php — traitement des photos signalées depuis l'appli.
//
// Accès par la clé d'administration (admin_token dans config.php), tapée dans
// la page à chaque visite : rien n'est gardé dans le navigateur. Pour chaque
// signalement : retirer la photo du cadre, ou l'ignorer.

define('TELEINK', 1);
require __DIR__ . '/lib/common.php';
require __DIR__ . '/lib/store.php';
require __DIR__ . '/lib/logic.php';
require __DIR__ . '/lib/ratelimit.php';
require __DIR__ . '/lib/reports.php';
require __DIR__ . '/lib/page.php';
tk_redirect_https_pages();
header('Cache-Control: no-store');

$cfg = tk_config();
$secret = (string)($cfg['admin_token'] ?? '');
$token = (string)($_POST['token'] ?? '');
$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$message = '';

tk_page_head('TeleInk — signalements');

if ($secret === '') {
    echo '<h1>Page désactivée</h1><p>Renseignez <span class="code">admin_token</span> dans config.php pour traiter '
        . 'les photos signalées.</p>';
    tk_page_foot();
    exit;
}

$ok = $method === 'POST' && $token !== '' && hash_equals($secret, $token);
if ($method === 'POST' && !$ok) {
    tk_rate_take('admin_fail', 'essais'); // au-delà de la limite : 429
    $message = 'Clé incorrecte.';
}
if (!$ok) {
    ?>
    <h1>Photos signalées</h1>
    <?php if ($message !== '') { ?><p class="err"><?= tk_h($message) ?></p><?php } ?>
    <form method="post">
      <p><label for="token">Clé d’administration (admin_token de config.php)</label></p>
      <input id="token" name="token" type="password" autocomplete="current-password" required
             style="width:100%;padding:12px;border-radius:10px;border:1.5px solid var(--line);font-size:16px">
      <button class="btn" type="submit" style="width:100%;border:0;font-size:16px">Ouvrir</button>
    </form>
    <?php
    tk_page_foot();
    exit;
}

// --- Action sur un signalement
$action = (string)($_POST['action'] ?? '');
$sid = tk_normalize_id((string)($_POST['screen'] ?? ''));
$img = (string)($_POST['img'] ?? '');
if ($action === 'remove' && tk_valid_screen_id($sid) && tk_valid_image_id($img)) {
    $store = new TkScreenStore($sid);
    if ($store->exists()) {
        $store->lock();
        $screen = $store->load();
        if ($screen && tk_find_image($screen, $img)) {
            tk_drop_image($screen, $img);
            $store->save($screen);
            $store->deleteImageFiles($img);
        }
        $store->unlock();
    }
    tk_report_set_status($sid, $img, 'removed');
    $message = 'Photo retirée du cadre.';
} elseif ($action === 'dismiss' && tk_valid_screen_id($sid) && tk_valid_image_id($img)) {
    tk_report_set_status($sid, $img, 'dismissed');
    $message = 'Signalement classé sans suite.';
}

// --- Liste
$all = tk_report_read();
$open = array_values(array_filter($all, function ($r) {
    return ($r['status'] ?? '') === 'open';
}));
$done = count($all) - count($open);
$base = tk_base_url();
?>
<h1>Photos signalées</h1>
<?php if ($message !== '') { ?><p><strong><?= tk_h($message) ?></strong></p><?php } ?>
<p><?= count($open) ?> à traiter · <?= $done ?> déjà traité<?= $done > 1 ? 's' : '' ?>.</p>
<?php
$seen = [];
foreach ($open as $r) {
    $key = $r['screen'] . '/' . $r['img'];
    if (isset($seen[$key])) {
        continue; // plusieurs signalements de la même photo : une seule carte
    }
    $seen[$key] = true;
    $count = count(array_filter($open, function ($x) use ($r) {
        return $x['screen'] === $r['screen'] && $x['img'] === $r['img'];
    }));
    $store = new TkScreenStore($r['screen']);
    $screen = $store->exists() ? $store->load() : null;
    $exists = $screen && tk_find_image($screen, $r['img']);
    $frameName = $screen['settings']['name'] ?? '(cadre supprimé)';
    ?>
    <hr style="border:0;border-top:1px solid var(--line);margin:20px 0">
    <?php if ($exists) { ?>
      <img src="<?= tk_h($base . '/api.php?a=thumb&screen=' . rawurlencode($r['screen']) . '&img=' . rawurlencode($r['img'])) ?>"
           alt="Photo signalée" style="width:100%;border-radius:12px;background:#fff">
    <?php } else { ?>
      <p class="small">La photo n’est plus sur le cadre.</p>
    <?php } ?>
    <p class="small">
      <strong><?= tk_h(TK_REPORT_LABELS[$r['reason']] ?? $r['reason']) ?></strong>
      <?= $count > 1 ? '· signalée ' . $count . ' fois' : '' ?> · <?= tk_h(date('d/m/Y H:i', (int)$r['t'])) ?><br>
      <?php if (($r['note'] ?? '') !== '') { ?>« <?= tk_h($r['note']) ?> »<br><?php } ?>
      Cadre « <?= tk_h($frameName) ?> » (<span class="code"><?= tk_h($r['screen']) ?></span>)
      <?php if (($r['sender'] ?? '') !== '') { ?>· envoyée par <?= tk_h($r['sender']) ?><?php } ?>
      <?php if (($r['caption'] ?? '') !== '') { ?><br>Petit mot : « <?= tk_h($r['caption']) ?> »<?php } ?>
    </p>
    <form method="post" style="display:flex;gap:10px">
      <input type="hidden" name="token" value="<?= tk_h($token) ?>">
      <input type="hidden" name="screen" value="<?= tk_h($r['screen']) ?>">
      <input type="hidden" name="img" value="<?= tk_h($r['img']) ?>">
      <button class="btn" name="action" value="remove" type="submit"
              style="flex:1;border:0;font-size:15px;margin-top:8px">Retirer la photo</button>
      <button class="btn alt" name="action" value="dismiss" type="submit"
              style="flex:1;font-size:15px;margin-top:8px">Ignorer</button>
    </form>
    <?php
}
if (!$open) {
    echo '<p>Aucun signalement en attente.</p>';
}
?>
<form method="post">
  <input type="hidden" name="token" value="<?= tk_h($token) ?>">
  <button class="btn alt" type="submit" style="width:100%;font-size:15px">Actualiser</button>
</form>
<?php
tk_page_foot();
