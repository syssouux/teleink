<?php
// app.php — installer l'appli TeleInk (lien du petit QR code affiché par le
// cadre pendant sa configuration, et des invitations).

define('TELEINK', 1);
require __DIR__ . '/lib/common.php';
tk_redirect_https_pages();
require __DIR__ . '/lib/page.php';

$links = tk_app_links();
$platform = tk_ua_platform();
$order = $platform === 'ios' ? ['ios', 'android'] : ['android', 'ios'];
$labels = ['android' => 'Télécharger pour Android', 'ios' => 'Télécharger pour iPhone'];

tk_page_head('Installer TeleInk');
?>
    <h1>Installer l’appli TeleInk</h1>
    <p>Avec l’appli, vous envoyez vos photos sur le cadre directement depuis la galerie de votre téléphone,
      et vous configurez un nouveau cadre en deux minutes.</p>
<?php
$shown = 0;
foreach ($order as $i => $p) {
    if ($links[$p]) {
        $cls = $shown === 0 ? 'btn' : 'btn alt';
        echo '    <a class="' . $cls . '" href="' . tk_h($links[$p]) . '">' . tk_h($labels[$p]) . "</a>\n";
        $shown++;
    }
}
if ($shown === 0): ?>
    <p class="err" style="margin-top:18px">L’appli n’est pas encore disponible au téléchargement ici.</p>
    <p>Demandez-la à la personne qui vous a invité.</p>
<?php elseif ($platform === 'android' && $links['android'] && strpos($links['android'], '.apk') !== false): ?>
    <p class="small" style="margin-top:18px">Android peut demander d’autoriser l’installation depuis votre
      navigateur : acceptez, puis ouvrez le fichier téléchargé.</p>
<?php endif;
tk_page_foot();
