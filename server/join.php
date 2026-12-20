<?php
// join.php — page ouverte depuis un lien de partage (WhatsApp, SMS, e-mail…).
// Elle ouvre l'appli TeleInk, qui ajoute aussitôt le cadre ; sans l'appli,
// elle propose de l'installer.

define('TELEINK', 1);
require __DIR__ . '/lib/common.php';
require __DIR__ . '/lib/store.php';
require __DIR__ . '/lib/page.php';
tk_redirect_https_pages();

$cfg = tk_config();
$id = tk_normalize_id($_GET['id'] ?? '');
$name = null;
if (tk_valid_screen_id($id)) {
    $store = new TkScreenStore($id);
    if ($store->exists()) {
        $screen = $store->load();
        $name = $screen['settings']['name'] ?? null;
    }
}
$valid = $name !== null;
$base = tk_base_url();
$query = 'id=' . rawurlencode($id) . '&server=' . rawurlencode($base);
$appLink = 'teleink://join?' . $query;
$platform = tk_ua_platform();
$installUrl = $base . '/app.php';
if ($platform === 'android' && !empty($cfg['app_android_package'])) {
    // Android : ouvre l'appli si elle est installée, sinon la page de téléchargement
    $appLink = 'intent://join?' . $query . '#Intent;scheme=teleink;package=' . $cfg['app_android_package']
        . ';S.browser_fallback_url=' . rawurlencode($installUrl) . ';end';
}

tk_page_head('TeleInk' . ($valid ? ' — ' . $name : ''));
if ($valid): ?>
    <h1>Vous êtes invité sur le cadre « <?= tk_h($name) ?> »</h1>
    <p>Vos photos s’afficheront sur ce cadre : il suffira de les partager depuis votre galerie vers TeleInk.</p>
    <a class="btn" id="open" href="<?= tk_h($appLink) ?>">Ouvrir dans l’appli TeleInk</a>
    <a class="btn alt" href="<?= tk_h($installUrl) ?>">Je n’ai pas encore l’appli</a>
    <p class="small" style="margin-top:22px">Une fois l’appli installée, revenez sur ce message et touchez de
      nouveau le lien. Code du cadre, si on vous le demande : <span class="code"><?= tk_h(tk_format_id($id)) ?></span></p>
    <script>
      // Tentative d'ouverture automatique (le bouton reste là si le navigateur la bloque)
      setTimeout(function () { window.location.href = document.getElementById('open').href; }, 250);
    </script>
<?php else: ?>
    <h1 class="err">Lien invalide</h1>
    <p>Ce lien ne correspond à aucun cadre. Vérifiez le message reçu ou demandez un nouveau partage.</p>
<?php endif;
tk_page_foot();
